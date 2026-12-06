create or replace function public.ndstaff_referral_inbox(p_action text default 'list',p_kind text default null,p_id text default null,p_reason text default '')
returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=auth.uid(); item jsonb; queue jsonb;
begin
 if actor is null or public.ndstaff_my_employee_id() is null then raise exception '需要在职员工账号'; end if;
 select coalesce(jsonb_agg(to_jsonb(q) order by q.created_at,q.id),'[]') into queue from (
 select 'staff' kind,r.id::text id,r.customer_name customer,coalesce(nullif(e.nickname,''),e.name) referrer,r.applicant_branch branch,r.created_at
 from public.ndacc_staff_referral_requests r join public.employees e on e.id=r.employee_id where r.status='pending' and r.applicant_user_id<>actor and public.ndacc_referral_reviewer(r.review_branch)
 union all
 select 'member',r.id::text,t.full_name,s.full_name,r.branch,r.created_at from public.ndacc_member_referral_requests r join public.nd_pro_beta_member_master s on s.id=r.referrer join public.nd_pro_beta_member_master t on t.id=r.referred where r.status='pending' and r.applicant<>actor and public.ndacc_referral_reviewer(case r.branch when 'Eco Botanic' then 'Nusa Bestari' else 'Eco Botanic' end)
 ) q;
 if p_action='list' then return queue; end if;
 select x into item from jsonb_array_elements(queue) x where x->>'kind'=p_kind and x->>'id'=p_id;
 if item is null then raise exception '申请已处理或无审核权限'; end if;
 if p_action='proof' and p_kind='staff' then return public.ndacc_referral_proof(p_id::uuid);end if;
 if p_action not in ('approved','rejected') or p_action is null then raise exception '无效操作';end if;
 if p_kind='staff' then return public.ndacc_referral_review(p_id::uuid,p_action,p_reason);end if;
 perform public.ndacc_review_member_referral(p_id::bigint,p_action='approved');return jsonb_build_object('ok',true);
end $$;
revoke all on function public.ndstaff_referral_inbox(text,text,text,text) from public,anon;
grant execute on function public.ndstaff_referral_inbox(text,text,text,text) to authenticated,ndstaff_user;
