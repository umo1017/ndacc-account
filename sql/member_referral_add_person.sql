create function public.ndacc_propose_referred_member(p_customer uuid,p_referred bigint,p_branch text)
returns void language plpgsql security definer set search_path='' as $$
declare ctx jsonb; source_id bigint;
begin
 if auth.uid() is null or public.nd_pro_beta_is_umo() is not true then raise exception '需要会员管理权限'; end if;
 ctx:=public.nd_pro_beta_customer_context(p_customer);
 if (ctx->>'member_linked')::boolean is not true or (ctx->>'customer_id')::uuid is distinct from p_customer then raise exception '会员尚未绑定'; end if;
 source_id:=(ctx->>'member_id')::bigint;
 if source_id=p_referred or not exists(select from public.nd_pro_beta_member_master where id=p_referred and is_active) then raise exception '请选择其他有效会员'; end if;
 if exists(select from public.nd_pro_beta_member_referrals where referred_member_id=p_referred) or exists(select from public.nd_pro_beta_staff_referrals where referred_member_id=p_referred) then raise exception '该会员已有固定推荐人'; end if;
 insert into public.ndacc_member_referral_requests(referrer,referred,applicant,branch) values(source_id,p_referred,auth.uid(),p_branch);
exception when unique_violation then raise exception '该会员已有待审核推荐人';
end $$;
revoke all on function public.ndacc_propose_referred_member(uuid,bigint,text) from public,anon;
grant execute on function public.ndacc_propose_referred_member(uuid,bigint,text) to authenticated;