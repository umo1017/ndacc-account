create or replace function public.ndacc_before_cutoff_referral() returns trigger language plpgsql security definer set search_path='' as $$
declare mid bigint;cid uuid;code text;
begin
 if statement_timestamp() >= timestamptz '2026-12-10 00:00:00+08' or new.status <> 'pending' then return new; end if;
 if tg_table_name='ndacc_staff_referral_requests' then
 perform pg_advisory_xact_lock(20261203,106);
lock table public.nd_pro_beta_member_master in share row exclusive mode;
if not public.ndacc_new_referral_eligible(new.phone,new.customer_name) then raise exception 'Eligibility changed. Review the customer record';end if;
select id into cid from public.nd_pro_beta_customers where public.nd_pro_beta_normalize_phone(phone)=new.phone for update;
if cid is null then insert into public.nd_pro_beta_customers(full_name,phone,created_by) values(new.customer_name,new.phone,auth.uid()) returning id into cid;end if;
select member_code into code from public.nd_pro_beta_customer_profiles where customer_id=cid;
select id into mid from public.nd_pro_beta_member_master where phone_normalized=new.phone for update;
if mid is null then insert into public.nd_pro_beta_member_master(full_name,phone,member_code) values(new.customer_name,new.phone,code) returning id into mid;end if;
insert into public.nd_pro_beta_member_links(member_id,beta_customer_id,linked_by) select mid,cid::text,auth.uid() where not exists(select 1 from public.nd_pro_beta_member_links where member_id=mid and beta_customer_id=cid::text);
insert into public.nd_pro_beta_staff_referrals(referrer_employee_id,referred_member_id,created_by,change_reason) values(new.employee_id,mid,auth.uid(),'Pre-cutoff invitation '||new.id::text);
 new.member_id:=mid;new.decided_at:=now();new.reason:='历史规则自动通过';
 else
 insert into public.nd_pro_beta_member_referrals(referrer_member_id,referred_member_id) values(new.referrer,new.referred);
 new.reviewed_at:=now();
 end if;
 new.status:='approved';return new;
end $$;
revoke all on function public.ndacc_before_cutoff_referral() from public,anon,authenticated;
create trigger ndacc_referral_cutoff before insert on public.ndacc_staff_referral_requests for each row execute function public.ndacc_before_cutoff_referral();
create trigger ndacc_referral_cutoff before insert on public.ndacc_member_referral_requests for each row execute function public.ndacc_before_cutoff_referral();
CREATE OR REPLACE FUNCTION public.ndstaff_submit_referral(p_request uuid, p_name text, p_phone text, p_image text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare eid bigint:=public.ndstaff_my_employee_id();b text;ph text:=public.nd_pro_beta_normalize_phone(p_phone);bytes bytea;prior public.ndacc_staff_referral_requests;
begin
if auth.uid() is null or eid is null then raise exception 'Employee account required' using errcode='42501';end if;
if p_request is null or p_name is null or length(trim(p_name)) not between 1 and 120 or ph is null or ph !~ '^[0-9]{8,15}$' or p_image is null or length(p_image)>710000 or left(p_image,23)<>'data:image/jpeg;base64,' then raise exception 'Invalid name, phone or JPEG proof';end if;
bytes:=decode(substring(p_image from 24),'base64');if octet_length(bytes) not between 4 and 524288 or substring(bytes from 1 for 3)<>decode('ffd8ff','hex') or substring(bytes from octet_length(bytes)-1 for 2)<>decode('ffd9','hex') then raise exception 'Invalid JPEG proof';end if;
perform pg_advisory_xact_lock(hashtextextended('nd_staff_referral_phone:'||ph,0));
select * into prior from public.ndacc_staff_referral_requests where id=p_request;
if found then if prior.applicant_user_id=auth.uid() and prior.phone=ph and prior.customer_name=trim(p_name) and prior.proof=bytes then return jsonb_build_object('ok',true,'status',prior.status);end if;raise exception 'Request changed';end if;
b:=public.ndstaff_my_branch_day_v490(now())->>'branch';
if b is null or b not in ('Eco Botanic','Nusa Bestari') then raise exception 'Assigned branch required';end if;
if not public.ndacc_new_referral_eligible(ph,p_name) or exists(select 1 from public.ndacc_staff_referral_requests where phone=ph and status in ('pending','approved')) then raise exception 'This referral requires front desk verification';end if;
insert into public.ndacc_staff_referral_requests(id,employee_id,applicant_user_id,applicant_branch,review_branch,customer_name,phone,proof) values(p_request,eid,auth.uid(),b,case b when 'Eco Botanic' then 'Nusa Bestari' else 'Eco Botanic' end,trim(p_name),ph,bytes);
return jsonb_build_object('ok',true,'status',(select status from public.ndacc_staff_referral_requests where id=p_request));end $function$
;
update public.ndacc_legacy_referral_review q set review_status='APPROVED',reviewed_at=now(),updated_at=now(),review_note='历史推荐自动通过 · 2026-12-10 MYT 前' from public.nd_legacy_member_referrals r where r.id=q.legacy_referral_id and r.referred_at < timestamp '2026-12-10' and q.review_status='PENDING_REVIEW';

alter table public.nd_pro_beta_customers add column if not exists person_category text check(person_category in ('employee','customer','partner'));
create or replace function public.ndacc_invite_profile(p_member bigint) returns table(is_staff boolean, employee_id bigint) language sql stable set search_path='' as $$
with profile as (select c.* from public.nd_pro_beta_member_links l join public.nd_pro_beta_customers c on c.id::text=l.beta_customer_id where l.member_id=p_member),
staff as (select * from profile where person_category='employee' or (person_category is distinct from 'partner' and full_name ~* '^\s*nd\s*[-–—]')),
matches as (select distinct e.id from staff c join public.employees e on public.nd_pro_beta_normalize_phone(e.phone)=public.nd_pro_beta_normalize_phone(c.phone) where length(public.nd_pro_beta_normalize_phone(c.phone))>=8)
select exists(select from staff),(select min(id) from matches having count(*)=1 and (select count(*) from profile)=1)
$$;
revoke all on function public.ndacc_invite_profile(bigint) from public,anon,authenticated;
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
    IF v_staff_id IS NULL AND v_customer_id IS NULL THEN
      select case when q.proposed_referrer_type='STAFF' then q.proposed_employee_id end,case when q.proposed_referrer_type='CUSTOMER' then q.proposed_referrer_member_id end,
             r.referred_at at time zone 'Asia/Kuala_Lumpur',r.referred_at at time zone 'Asia/Kuala_Lumpur'
        into v_staff_id,v_customer_id,v_staff_created,v_customer_created
      from public.ndacc_legacy_referral_review q join public.nd_legacy_member_referrals r on r.id=q.legacy_referral_id
      where q.proposed_referred_member_id=s.member_id and q.review_status='APPROVED' and q.match_status in ('READY_FOR_REVIEW','CODE_AND_NAME_MATCHED','MANUALLY_VERIFIED')
      and (select count(*) from public.ndacc_legacy_referral_review x where x.proposed_referred_member_id=s.member_id and x.review_status in ('APPROVED','BOUND'))=1;
    END IF;
    IF v_customer_id is not null and (select is_staff from public.ndacc_invite_profile(v_customer_id)) THEN
      select employee_id into v_staff_id from public.ndacc_invite_profile(v_customer_id);
      if v_staff_id is null then return jsonb_build_object('status','review_required','reason','EMPLOYEE_ACCOUNT_LINK_REQUIRED');end if;
      v_staff_created:=v_customer_created;v_customer_id:=null;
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

create table public.ndacc_invitation_disbursements(id bigint generated always as identity primary key,staff_id bigint references public.employees,member_id bigint references public.nd_pro_beta_member_master,amount numeric(14,2) not null check(amount>0),paid_at timestamptz not null default now(),reference text not null unique,check(num_nonnulls(staff_id,member_id)=1));
alter table public.ndacc_invitation_disbursements enable row level security;
revoke all on public.ndacc_invitation_disbursements from public,anon,authenticated;
create function public.ndacc_invite_accounts(p_kind text,p_pending boolean default false,p_profile bigint default null) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare category text:=p_kind; scope_id bigint:=p_profile; staff boolean; emp bigint; result jsonb;
begin
 if auth.uid() is null or not coalesce(public.nd_pro_beta_is_umo(),false) then raise exception '需要推荐账户管理权限' using errcode='42501'; end if;
 if p_profile is not null then select is_staff,employee_id into staff,emp from public.ndacc_invite_profile(p_profile);
 if staff then category:='STAFF';scope_id:=emp;if emp is null then return jsonb_build_object('kind',category,'unlinked',true);end if; else category:='CUSTOMER';end if;end if;
 if category not in ('STAFF','CUSTOMER') then raise exception '类别无效';end if;
 with relations(kind,owner,original,target,person,identity_key,pending) as (
 select q.proposed_referrer_type,coalesce(q.proposed_employee_id,q.proposed_referrer_member_id),r.recommender_name,q.proposed_referred_member_id,r.referred_member_name,coalesce(nullif(r.referred_phone_normalized,''),r.id::text),q.review_status in ('PENDING_REVIEW','HOLD') from public.ndacc_legacy_referral_review q join public.nd_legacy_member_referrals r on r.id=q.legacy_referral_id where q.review_status<>'REJECTED'
 union all select 'STAFF',referrer_employee_id,null,referred_member_id,null,null,false from public.nd_pro_beta_staff_referrals
 union all select 'CUSTOMER',referrer_member_id,null,referred_member_id,null,null,false from public.nd_pro_beta_member_referrals
 union all select 'STAFF',employee_id,null,member_id,customer_name,phone,true from public.ndacc_staff_referral_requests where status='pending'
 union all select 'CUSTOMER',referrer,null,referred,null,null,true from public.ndacc_member_referral_requests where status='pending'),
 resolved as (select case when f.is_staff then 'STAFF' else r.kind end kind,case when f.is_staff then f.employee_id else r.owner end owner,coalesce(r.original,orig.full_name) original,r.target,coalesce(m.full_name,r.person) person,coalesce('m:'||r.target,'h:'||r.identity_key) k from relations r left join lateral public.ndacc_invite_profile(case when r.kind='CUSTOMER' then r.owner end) f on true left join public.nd_pro_beta_member_master m on m.id=r.target left join public.nd_pro_beta_member_master orig on r.kind='CUSTOMER' and orig.id=r.owner where r.pending=p_pending),
 people as (select distinct on(owner,case when owner is null then original end,k) owner,original,k,person from resolved where kind=category and (p_profile is null or owner=scope_id) order by owner,case when owner is null then original end,k,person),
 earned as (select coalesce(r.referrer_employee_id,r.referrer_member_id) owner,r.business_date as day,r.id,r.commission_amount amount,r.calculation_snapshot->'items' items,m.full_name person from public.nd_pro_beta_referral_commission_records r left join public.nd_pro_beta_member_master m on m.id=r.referred_member_id where r.referrer_type=category and r.status='pending' and r.commission_amount>0 and not public.nd_pro_beta_refund_hold_v193(r.order_id) and not public.nd_pro_beta_checkout_void_review_v181(r.order_id) and (p_profile is null or coalesce(r.referrer_employee_id,r.referrer_member_id)=scope_id)),
 paid as (select coalesce(staff_id,member_id) owner,paid_at,amount,reference from public.ndacc_invitation_disbursements where (staff_id is not null)=(category='STAFF')),
 accounts as (select owner,case when owner is null then original end label from people union select owner,null from earned where not p_pending union select owner,null from paid where not p_pending and (p_profile is null or owner=scope_id) union select scope_id,null where p_profile is not null)
 select jsonb_agg(to_jsonb(a) order by a.name) into result from (select k.owner,coalesce(nullif(e.nickname,''),e.name,m.full_name,k.label,'未命名') name,
 coalesce((select jsonb_agg(p.person order by p.person) from people p where p.owner is not distinct from k.owner and (k.owner is not null or p.original=k.label)),'[]') people,
 (select coalesce(sum(amount),0) from earned where owner=k.owner) total,
 (select coalesce(sum(amount),0) from paid where owner=k.owner) paid,
 coalesce((select jsonb_agg(to_jsonb(x)-'owner' order by x.day desc,x.id desc) from earned x where x.owner=k.owner),'[]') ledger,
 coalesce((select jsonb_agg(to_jsonb(x)-'owner' order by x.paid_at desc) from paid x where x.owner=k.owner),'[]') payments
 from accounts k left join public.employees e on category='STAFF' and e.id=k.owner left join public.nd_pro_beta_member_master m on category='CUSTOMER' and m.id=k.owner) a;
 return jsonb_build_object('kind',category,'accounts',coalesce(result,'[]'));end $$;
revoke all on function public.ndacc_invite_accounts(text,boolean,bigint) from public,anon;
grant execute on function public.ndacc_invite_accounts(text,boolean,bigint) to authenticated;

create function public.ndacc_guard_historical_referrer() returns trigger language plpgsql set search_path='' security definer as $$
begin
 if exists(select 1 from public.ndacc_legacy_referral_review q where q.proposed_referred_member_id=new.referred_member_id and q.review_status='APPROVED' and q.match_status in ('READY_FOR_REVIEW','CODE_AND_NAME_MATCHED','MANUALLY_VERIFIED') and (q.proposed_referrer_type is distinct from tg_argv[0] or coalesce(q.proposed_employee_id,q.proposed_referrer_member_id) is distinct from (to_jsonb(new)->>tg_argv[1])::bigint)) then raise exception '此会员已有历史推荐人';end if;
 return new;
end $$;
revoke all on function public.ndacc_guard_historical_referrer() from public,anon,authenticated;
create trigger ndacc_guard_historical_referrer before insert on public.nd_pro_beta_member_referrals for each row execute function public.ndacc_guard_historical_referrer('CUSTOMER','referrer_member_id');
create trigger ndacc_guard_historical_referrer before insert on public.nd_pro_beta_staff_referrals for each row execute function public.ndacc_guard_historical_referrer('STAFF','referrer_employee_id');