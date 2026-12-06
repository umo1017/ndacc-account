CREATE OR REPLACE FUNCTION public.ndacc_invite_accounts(p_kind text, p_pending boolean DEFAULT false, p_profile bigint DEFAULT NULL::bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
 earned as (select coalesce(r.referrer_employee_id,r.referrer_member_id) owner,'m:'||r.referred_member_id as member_key,r.business_date as day,r.id,r.commission_amount amount,r.calculation_snapshot->'items' items,m.full_name person from public.nd_pro_beta_referral_commission_records r left join public.nd_pro_beta_member_master m on m.id=r.referred_member_id where r.referrer_type=category and r.status='pending' and r.commission_amount>0 and not public.nd_pro_beta_refund_hold_v193(r.order_id) and not public.nd_pro_beta_checkout_void_review_v181(r.order_id) and (p_profile is null or coalesce(r.referrer_employee_id,r.referrer_member_id)=scope_id)),
 paid as (select coalesce(staff_id,member_id) owner,paid_at,amount,reference from public.ndacc_invitation_disbursements where (staff_id is not null)=(category='STAFF')),
 accounts as (select owner,case when owner is null then original end label from people union select owner,null from earned where not p_pending union select owner,null from paid where not p_pending and (p_profile is null or owner=scope_id) union select scope_id,null where p_profile is not null)
 select jsonb_agg(to_jsonb(a) order by a.name) into result from (select k.owner,coalesce(nullif(e.nickname,''),e.name,m.full_name,k.label,'未命名') name,
 coalesce((select jsonb_agg(p.person order by p.person) from people p where p.owner is not distinct from k.owner and (k.owner is not null or p.original=k.label)),'[]') people,
 coalesce((select jsonb_agg(jsonb_build_object('key',case when p.k like 'm:%' then p.k else 'legacy:'||md5(p.k) end,'name',p.person) order by p.person,p.k) from people p where p.owner is not distinct from k.owner and (k.owner is not null or p.original=k.label)),'[]') invitees,
 (select coalesce(sum(amount),0) from earned where owner=k.owner) total,
 (select coalesce(sum(amount),0) from paid where owner=k.owner) paid,
 coalesce((select jsonb_agg(to_jsonb(x)-'owner' order by x.day desc,x.id desc) from earned x where x.owner=k.owner),'[]') ledger,
 coalesce((select jsonb_agg(to_jsonb(x)-'owner' order by x.paid_at desc) from paid x where x.owner=k.owner),'[]') payments
 from accounts k left join public.employees e on category='STAFF' and e.id=k.owner left join public.nd_pro_beta_member_master m on category='CUSTOMER' and m.id=k.owner) a;
 return jsonb_build_object('kind',category,'accounts',coalesce(result,'[]'));end $function$
;