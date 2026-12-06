create table public.ndacc_member_referral_requests (
 id bigint generated always as identity primary key,
 referrer bigint not null references public.nd_pro_beta_member_master(id),
 referred bigint not null references public.nd_pro_beta_member_master(id),
 applicant uuid not null,
 branch text not null check (branch in ('Eco Botanic','Nusa Bestari')),
 status text not null default 'pending' check(status in ('pending','approved','rejected')),
 created_at timestamptz not null default now(),
 reviewer uuid, reviewed_at timestamptz,
 check(referrer <> referred)
);
create unique index ndacc_member_request_pending on public.ndacc_member_referral_requests(referred) where status='pending';
alter table public.ndacc_member_referral_requests enable row level security;
revoke all on public.ndacc_member_referral_requests from public,anon,authenticated;
grant select on public.ndacc_member_referral_requests to authenticated;
create policy member_request_visibility on public.ndacc_member_referral_requests for select to authenticated using
 (public.nd_pro_beta_is_umo() or applicant=auth.uid() or public.ndacc_referral_reviewer(case branch when 'Eco Botanic' then 'Nusa Bestari' else 'Eco Botanic' end));

create function public.ndacc_propose_member_referral(p_customer uuid,p_referrer bigint,p_branch text) returns void
language plpgsql security definer set search_path='' as $$
declare target bigint; ctx jsonb;
begin
 if auth.uid() is null or public.nd_pro_beta_is_umo() is not true then raise exception '需要会员管理权限'; end if;
 ctx:=public.nd_pro_beta_customer_context(p_customer);
 if (ctx->>'member_linked')::boolean is not true or (ctx->>'customer_id')::uuid is distinct from p_customer then raise exception '会员尚未绑定'; end if;
 target:=(ctx->>'member_id')::bigint;
 if not exists(select 1 from public.nd_pro_beta_member_master where id=p_referrer and is_active) then raise exception '请选择有效会员'; end if;
 if exists(select 1 from public.nd_pro_beta_member_referrals where referred_member_id=target) or exists(select 1 from public.nd_pro_beta_staff_referrals where referred_member_id=target) then raise exception '已有推荐人'; end if;
 insert into public.ndacc_member_referral_requests(referrer,referred,applicant,branch) values(p_referrer,target,auth.uid(),p_branch);
end $$;
create function public.ndacc_review_member_referral(p_request bigint,p_approve boolean) returns void
language plpgsql security definer set search_path='' as $$
declare r public.ndacc_member_referral_requests;
begin
 select * into strict r from public.ndacc_member_referral_requests where id=p_request for update;
 if auth.uid() is null or r.applicant=auth.uid() or r.status<>'pending' or public.ndacc_referral_reviewer(case r.branch when 'Eco Botanic' then 'Nusa Bestari' else 'Eco Botanic' end) is not true then raise exception '需要另一分行独立审核'; end if;
 if p_approve then
 insert into public.nd_pro_beta_member_referrals(referrer_member_id,referred_member_id) values(r.referrer,r.referred);
 end if;
 update public.ndacc_member_referral_requests set status=case when p_approve then 'approved' else 'rejected' end,reviewer=auth.uid(),reviewed_at=now() where id=p_request;
end $$;
revoke all on function public.ndacc_propose_member_referral(uuid,bigint,text),public.ndacc_review_member_referral(bigint,boolean) from public,anon;
grant execute on function public.ndacc_propose_member_referral(uuid,bigint,text),public.ndacc_review_member_referral(bigint,boolean) to authenticated;
CREATE OR REPLACE FUNCTION public.ndacc_referral_review_list(p_status text, p_offset integer, p_limit integer, p_request_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin if auth.uid() is null or not(public.is_ndacc_admin() or public.ndacc_referral_reviewer('Eco Botanic') or public.ndacc_referral_reviewer('Nusa Bestari')) then raise exception 'Reviewer required' using errcode='42501';end if;
if p_status not in ('pending','approved','rejected') or p_limit is null or p_limit not between 1 and 50 or p_offset is null or p_offset<0 then raise exception 'Invalid page';end if;
return coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'status',r.status,'customer_name',r.customer_name,'customer_phone_masked','•••• '||right(r.phone,4),'applicant_name',r.staff_name,'inviter_name',r.staff_name,'inviter_type','staff','employee_id',r.employee_id,'applicant_user_id',r.applicant_user_id,'applicant_branch',r.applicant_branch,'review_branch',r.review_branch,'created_at',r.created_at,'can_review',r.allowed,'eligible',r.eligible,'proof_verified',true,'eligibility_label',case when r.status='approved' then '已绑定' when r.eligible then '已核对现有到店与交易记录' else '需要复核' end) order by r.created_at desc,r.id)
from (select x.employee_id,x.id,x.status,x.customer_name,x.phone,x.applicant_user_id,x.applicant_branch,x.review_branch,x.created_at,coalesce(nullif(e.nickname,''),e.name) staff_name,auth.uid()<>x.applicant_user_id and public.ndacc_referral_reviewer(x.review_branch) allowed,case when x.status='pending' then public.ndacc_new_referral_eligible(x.phone,x.customer_name) else false end eligible from public.ndacc_staff_referral_requests x join public.employees e on e.id=x.employee_id where x.status=p_status and (p_request_id is null or x.id=p_request_id) and (public.is_ndacc_admin() or public.ndacc_referral_reviewer(x.review_branch)) order by x.created_at desc,x.id limit p_limit offset p_offset) r),'[]'::jsonb);
end $function$

;
