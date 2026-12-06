CREATE OR REPLACE FUNCTION public.nd_system_setting_save(p_key text, p_value jsonb, p_revision integer)
 RETURNS nd_system_settings
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  email text;
  existing public.nd_system_settings%ROWTYPE;
  saved public.nd_system_settings%ROWTYPE;
  allowed text[];
  k text;
  v text;
BEGIN
  SELECT lower(u.email)
  INTO email
  FROM auth.users u
  WHERE u.id = auth.uid();

  IF email IS NULL
     OR email NOT IN (
       'umo1017@gmail.com',
       'mars83002566@gmail.com'
     )
  THEN
    RAISE EXCEPTION 'Owner access required'
      USING ERRCODE = '42501';
  END IF;

  IF jsonb_typeof(p_value) <> 'object'
     OR p_value IS NULL
  THEN
    RAISE EXCEPTION 'Invalid settings';
  END IF;

  allowed := CASE p_key
    WHEN 'referral_fees' THEN ARRAY['CARD','INSTALLMENT_3','INSTALLMENT_6','INSTALLMENT_12']
    WHEN 'appearance' THEN ARRAY[
      'accent', 'radius'
    ]
    WHEN 'contracts' THEN ARRAY[
      'normal_hours',
      'probation_months',
      'scope',
      'payment_schedule',
      'passport_purpose',
      'custodian',
      'additional_terms',
      'working_hours'
    ]
    WHEN 'report_labels' THEN ARRAY[
      'salary7',
      'salary14',
      'epf_total',
      'socso_eis_total',
      'taxpcb_employee',
      'sst',
      'petty_cash'
    ]
    WHEN 'receipts' THEN ARRAY[
      'workspace_default',
      'pdf_prefix'
    ]
    ELSE NULL
  END;

  IF p_key='referral_fees' THEN
    FOREACH k IN ARRAY allowed LOOP
      IF coalesce(p_value->>k,'') !~ '^[0-9]{1,3}([.][0-9]{1,2})?$' THEN
        RAISE EXCEPTION 'Invalid fee percentage: %', k;
      END IF;
      IF (p_value->>k)::numeric > 100 THEN RAISE EXCEPTION 'Maximum fee is 100%%'; END IF;
    END LOOP;
  END IF;
  IF allowed IS NULL THEN
    RAISE EXCEPTION 'Unknown settings section';
  END IF;

  FOR k, v IN
    SELECT * FROM jsonb_each_text(p_value)
  LOOP
    IF NOT k = ANY(allowed)
       OR length(v) > 4000
    THEN
      RAISE EXCEPTION 'Unsupported setting: %', k;
    END IF;
  END LOOP;

  IF p_key = 'appearance'
     AND (
       coalesce(p_value->>'accent', '')
         !~ '^#[0-9A-Fa-f]{6}$'
       OR coalesce(p_value->>'radius', '')
         !~ '^\d{1,2}$'
       OR (p_value->>'radius')::int
         NOT BETWEEN 0 AND 30
     )
  THEN
    RAISE EXCEPTION
      'Use a hex colour and corner radius from 0 to 30';
  END IF;

  IF p_key = 'contracts' THEN
    IF coalesce(p_value->>'normal_hours', '') <> ''
       AND (
         (p_value->>'normal_hours')::numeric <= 0
         OR (p_value->>'normal_hours')::numeric > 45
       )
    THEN
      RAISE EXCEPTION
        'Normal weekly hours must be from 1 to 45';
    END IF;

    IF coalesce(p_value->>'probation_months', '') <> ''
       AND (
         (p_value->>'probation_months')::numeric < 0
         OR (p_value->>'probation_months')::numeric > 24
       )
    THEN
      RAISE EXCEPTION 'Check probation months';
    END IF;
  END IF;

  IF p_key = 'receipts'
     AND coalesce(
       p_value->>'workspace_default',
       'capture'
     ) NOT IN (
       'capture', 'expenses', 'cards'
     )
  THEN
    RAISE EXCEPTION 'Invalid receipt workspace';
  END IF;

  PERFORM pg_advisory_xact_lock(
    hashtextextended('nd_setting:' || p_key, 0)
  );

  SELECT *
  INTO existing
  FROM public.nd_system_settings
  WHERE key = p_key
  FOR UPDATE;

  IF coalesce(existing.revision, 0)
     IS DISTINCT FROM p_revision
  THEN
    RAISE EXCEPTION
      'Settings changed in another session. Reload before saving.';
  END IF;

  INSERT INTO public.nd_system_settings(
    key, value, revision, updated_by
  )
  VALUES (
    p_key, p_value, 1, email
  )
  ON CONFLICT(key)
  DO UPDATE SET
    value = excluded.value,
    revision = public.nd_system_settings.revision + 1,
    updated_at = now(),
    updated_by = email
  RETURNING * INTO saved;

  INSERT INTO public.nd_system_settings_history(
    key,
    old_value,
    new_value,
    revision,
    changed_by
  )
  VALUES (
    p_key,
    existing.value,
    p_value,
    saved.revision,
    email
  );

  RETURN saved;
END;
$function$
;
CREATE OR REPLACE FUNCTION public.nd_pro_beta_preview_order_referral(p_order_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
    o public.nd_pro_beta_orders%ROWTYPE;
    s public.nd_pro_beta_checkout_settlements%ROWTYPE;
    v_staff_id bigint;
    v_customer_id bigint;
    v_staff_created timestamptz;
    v_customer_created timestamptz;
    v_type text;
    fee numeric := 0;
    gross numeric := 0;
    net_line numeric;
    fee_through numeric := 0;
    pay jsonb;
    method text;
    amount numeric;
    rate numeric;
    rates jsonb;
    reviewed public.ndacc_payment_cost_review_v484%ROWTYPE;
    v_line_total numeric;
    v_total numeric := 0;
    v_calculation jsonb;
    v_items jsonb := '[]'::jsonb;
    r record;
BEGIN
    SELECT *
    INTO STRICT o
    FROM public.nd_pro_beta_orders
    WHERE id = p_order_id;
    SELECT *
    INTO s
    FROM
    public.nd_pro_beta_checkout_settlements
    WHERE order_id = p_order_id;
    IF o.order_status <> 'paid'
       OR s.id IS NULL
    THEN
        RETURN jsonb_build_object(
            'status','waiting_payment',
            'order_id',p_order_id
        );
    END IF;
    IF s.member_id IS NULL THEN
        RETURN jsonb_build_object(
            'status','no_verified_member',
            'order_id',p_order_id
        );
    END IF;
    -- 不允许在付款后新增邀请关系
    -- 再自动追溯旧订单奖励
    SELECT
        referrer_employee_id,
        created_at
    INTO
        v_staff_id,
        v_staff_created
    FROM public.nd_pro_beta_staff_referrals
    WHERE referred_member_id = s.member_id;
    SELECT
        referrer_member_id,
        created_at
    INTO
        v_customer_id,
        v_customer_created
    FROM public.nd_pro_beta_member_referrals
    WHERE referred_member_id = s.member_id;
    IF v_staff_id IS NOT NULL
       AND v_customer_id IS NOT NULL
    THEN
        RETURN jsonb_build_object(
            'status','review_required',
            'reason','REFERRAL_RELATIONSHIP_CONFLICT'
        );
    END IF;
    IF v_staff_id IS NULL
       AND v_customer_id IS NULL
    THEN
        RETURN jsonb_build_object(
            'status','no_referral',
            'commission_amount',0,
            'order_id',p_order_id
        );
    END IF;
    IF coalesce(
        v_staff_created,
        v_customer_created
    ) > s.confirmed_at
    THEN
        RETURN jsonb_build_object(
            'status','review_required',
            'reason','REFERRAL_CREATED_AFTER_PAYMENT'
        );
    END IF;
    v_type := CASE
        WHEN v_staff_id IS NOT NULL
        THEN 'STAFF'
        ELSE 'CUSTOMER'
    END;
    -- ======================================
    -- 第一阶段只自动试算纯外部付款订单
    -- 防止储值购买与储值兑换重复奖励
    -- ======================================
    IF s.credit_amount <> 0
       OR s.points_amount <> 0
       OR s.voucher_amount <> 0
       OR s.external_amount <> s.order_total
    THEN
        RETURN jsonb_build_object(
            'status','review_required',
            'reason','MIXED_REDEMPTION_REVIEW',
            'actual_external_payment',
                s.external_amount
        );
    END IF;
    SELECT coalesce(sum(line_total),0)
    INTO v_line_total
    FROM public.nd_pro_beta_order_items
    WHERE order_id = p_order_id;
    IF v_line_total IS DISTINCT FROM
        s.external_amount
    THEN
        RETURN jsonb_build_object(
            'status','review_required',
            'reason','ITEM_PAYMENT_RECONCILIATION',
            'item_total',v_line_total,
            'external_amount',s.external_amount
        );
    END IF;
    -- ======================================
    -- 逐个项目计算
    -- 普通与优惠项目使用不同佣金率
    -- ======================================
    IF s.confirmed_at >= '2026-12-06 04:06:07.35727+00'::timestamptz THEN
        IF public.nd_pro_beta_checkout_void_review_v181(o.id) OR public.nd_pro_beta_refund_hold_v193(o.id)
           OR (SELECT count(*) FROM public.nd_pro_beta_checkout_settlements WHERE order_id=o.id) <> 1 THEN
            RETURN jsonb_build_object('status','review_required','reason','REFERRAL_SETTLEMENT_REVIEW');
        END IF;
        SELECT * INTO reviewed FROM public.ndacc_payment_cost_review_v484 WHERE order_id=o.id AND settlement_id=s.id;
        IF FOUND THEN
            IF reviewed.actual_received IS DISTINCT FROM s.external_amount OR reviewed.net_amount IS NULL THEN
                RETURN jsonb_build_object('status','review_required','reason','COST_REVIEW_MISMATCH');
            END IF;
            fee := s.external_amount-reviewed.net_amount;
        ELSE
            SELECT new_value INTO rates FROM public.nd_system_settings_history
            WHERE key='referral_fees' AND changed_at<=s.confirmed_at ORDER BY changed_at DESC,revision DESC LIMIT 1;
            IF jsonb_typeof(s.payment_details) IS DISTINCT FROM 'array' THEN
                RETURN jsonb_build_object('status','review_required','reason','PAYMENT_DETAILS_MISSING');
            END IF;
            FOR pay IN SELECT value FROM jsonb_array_elements(s.payment_details) LOOP
                method := upper(trim(pay->>'method'));
                IF method IN ('VISA','MASTER') THEN method:='CARD'; END IF;
                IF coalesce(pay->>'amount','') !~ '^[0-9]+([.][0-9]+)?$'
 THEN
                    RETURN jsonb_build_object('status','review_required','reason','INVALID_PAYMENT_AMOUNT');
                END IF;
                amount := (pay->>'amount')::numeric;
                rate := coalesce((rates->>method)::numeric,public.ndacc_payment_fee_rate_v488c6(method));
                IF amount<=0 OR amount<>round(amount,2) OR rate IS NULL OR method IN ('CREDIT','POINTS','VOUCHER') THEN
                    RETURN jsonb_build_object('status','review_required','reason','PAYMENT_FEE_REVIEW_REQUIRED');
                END IF;
                gross:=gross+amount;
                fee:=fee+round(amount*rate/100,2);
            END LOOP;
            IF gross IS DISTINCT FROM s.external_amount THEN
                RETURN jsonb_build_object('status','review_required','reason','PAYMENT_TOTAL_MISMATCH');
            END IF;
        END IF;
        IF fee NOT BETWEEN 0 AND s.external_amount OR EXISTS(SELECT 1 FROM public.nd_pro_beta_order_items WHERE order_id=o.id AND (line_total IS NULL OR line_total<0)) THEN
            RETURN jsonb_build_object('status','review_required','reason','INVALID_NET_PAYMENT');
        END IF;
    END IF;
    gross:=0;
    FOR r IN
        SELECT
            i.id,
            i.item_name,
            i.line_total,
            i.catalog_item_id,
            c.item_type,
            c.section_name,
            c.attributes->>'gift_inventory' AS gift_inventory,
            d.is_promotion,
            d.updated_at AS classification_updated_at
        FROM public.nd_pro_beta_order_items i
        LEFT JOIN public.nd_pro_beta_catalog_items c
            ON c.id = i.catalog_item_id
        LEFT JOIN
            public.nd_pro_beta_catalog_discount_config d
            ON d.catalog_item_id = i.catalog_item_id
        WHERE i.order_id = p_order_id
        ORDER BY i.id
    LOOP
        gross:=gross+r.line_total;
        net_line:=r.line_total+fee_through;
        fee_through:=coalesce(round(fee*gross/nullif(s.external_amount,0),2),0);
        net_line:=net_line-fee_through;
        -- Gift lines, including promotional stock, never earn a referral reward.
        IF r.section_name IN ('赠品','赠品库存') OR r.gift_inventory = 'true' THEN
            v_items := v_items || jsonb_build_array(jsonb_build_object(
                'order_item_id', r.id, 'catalog_item_id', r.catalog_item_id,
                'item_name', r.item_name, 'actual_amount', net_line, 'gross_amount',r.line_total,
                'status', 'calculated', 'referrer_type', v_type,
                'rule_code', 'GIFT_NO_REFERRAL', 'commission_rate', 0,
                'commission_amount', 0
            ));
            CONTINUE;
        END IF;
        -- 非护理项目暂时进入审核
        -- 不自行假定充值、产品或配套邀请比例
        IF r.item_type IS DISTINCT FROM 'service'
        THEN
            RETURN jsonb_build_object(
                'status','review_required',
                'reason','NON_SERVICE_REFERRAL_REVIEW',
                'order_item_id',r.id
            );
        END IF;
        IF r.is_promotion IS NULL
           OR r.classification_updated_at IS NULL
           OR r.classification_updated_at >
              s.confirmed_at
        THEN
            RETURN jsonb_build_object(
                'status','review_required',
                'reason','PROMOTION_CLASSIFICATION_REVIEW',
                'order_item_id',r.id
            );
        END IF;
        v_calculation :=
            public.nd_pro_beta_calculate_referral_amount(
                v_type,
                r.is_promotion,
                net_line,
                o.branch,
                v_staff_id,
                s.confirmed_at
            );
        IF v_calculation->>'status'
           IS DISTINCT FROM 'calculated'
        THEN
            RETURN v_calculation;
        END IF;
        v_total := v_total+
            (v_calculation->>'commission_amount')::numeric;
        v_items := v_items ||
            jsonb_build_array(
                v_calculation ||
                jsonb_build_object(
                    'order_item_id',r.id,
                    'item_name',r.item_name,
                    'catalog_item_id',
                        r.catalog_item_id
                )
            );
    END LOOP;
    RETURN jsonb_build_object(
        'status','calculated',
        'order_id',p_order_id,
        'settlement_id',s.id,
        'branch',o.branch,
        'referred_member_id',s.member_id,
        'referrer_type',v_type,
        'referrer_employee_id',v_staff_id,
        'referrer_member_id',v_customer_id,
        'actual_payment',s.external_amount,
        'payment_deduction',fee,
        'net_payment',s.external_amount-fee,
        'total_referral_commission',
            round(v_total,2),
        'payment_confirmed_at',s.confirmed_at,
        'items',v_items,
        'service_completion_required',false,
        'feedback_required',false,
        'display_section','REFERRAL_LIST',
        'preview_only',true,
        'commission_posted',false,
        'payroll_updated',false
    );
END;
$function$
;