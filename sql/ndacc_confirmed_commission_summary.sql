create or replace function public.ndacc_confirmed_commission_summary(p_branch text,p_business_date date)
returns table(employee_id bigint, confirmed_total numeric, staff_referral_total numeric)
language plpgsql stable security definer set search_path='' as $$
begin
  if not coalesce(public.nd_pro_beta_is_umo(),false) then
    raise exception 'Access denied' using errcode='42501';
  end if;
  return query select e.employee_id,sum(e.commission_amount),
    sum(e.commission_amount) filter(where e.commission_type='staff_referral')
  from public.ndstaff_commission_entries e
  where e.status='confirmed' and e.voided_at is null and e.branch=p_branch and e.business_date=p_business_date
  group by e.employee_id;
end;
$$;
revoke all on function public.ndacc_confirmed_commission_summary(text,date) from public,anon;
grant execute on function public.ndacc_confirmed_commission_summary(text,date) to authenticated;
