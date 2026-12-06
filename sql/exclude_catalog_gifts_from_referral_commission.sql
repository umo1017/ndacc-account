DO $$ BEGIN
 IF md5(pg_get_functiondef('public.nd_pro_beta_preview_order_referral(uuid)'::regprocedure)) <> '2eb354467cd897f9fc9e3b52bbc18011' THEN
   RAISE EXCEPTION 'Referral function changed; review migration before applying';
 END IF;
END $$;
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
        -- Gift lines, including promotional stock, never earn a referral reward.
        IF r.section_name IN ('赠品','赠品库存') OR r.gift_inventory = 'true' THEN
            v_items := v_items || jsonb_build_array(jsonb_build_object(
                'order_item_id', r.id, 'catalog_item_id', r.catalog_item_id,
                'item_name', r.item_name, 'actual_amount', r.line_total,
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
                r.line_total,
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
