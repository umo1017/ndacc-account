create or replace function public.ndacc_member_staff_referrer(p_customer_id uuid)
returns text language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare ctx jsonb;
begin
  ctx := public.nd_pro_beta_customer_context(p_customer_id);
  return (select e.name from public.nd_pro_beta_staff_referrals r
          join public.employees e on e.id = r.referrer_employee_id
          where r.referred_member_id = (ctx->>'member_id')::bigint);
end;
$$;
revoke all on function public.ndacc_member_staff_referrer(uuid) from public, anon;
grant execute on function public.ndacc_member_staff_referrer(uuid) to authenticated;
