create or replace function public.ndacc_report_orders_for_day(p_branch text,p_business_date date)
returns setof public.nd_pro_beta_orders language plpgsql stable security definer set search_path='' as $$
begin
  if not coalesce(public.nd_pro_beta_is_umo(),false) then
    raise exception 'Access denied' using errcode='42501';
  end if;
  if p_business_date is null or not isfinite(p_business_date) or p_branch is null then
    raise exception 'Invalid report date or branch';
  end if;
  return query
  select o.* from public.nd_pro_beta_order_business_days_v165 d
  join public.nd_pro_beta_orders o on o.id=d.order_id and o.branch=d.branch
  where d.branch=p_branch and d.business_date=p_business_date
  union all
  select o.* from public.nd_pro_beta_orders o
  left join public.nd_pro_beta_appointments a on a.id=o.appointment_id
  where o.branch=p_branch
    and not exists(select 1 from public.nd_pro_beta_order_business_days_v165 d where d.order_id=o.id)
    and case when o.appointment_id is null then
      public.nd_pro_beta_business_date_v165(o.branch,o.created_at)=p_business_date
    when a.branch=o.branch and a.customer_id is not distinct from o.customer_id and a.status not in ('cancelled','no_show') then
      public.nd_pro_beta_appointment_business_date_v166(a.id)=p_business_date
    else false end;
end;
$$;
revoke all on function public.ndacc_report_orders_for_day(text,date) from public,anon;
grant execute on function public.ndacc_report_orders_for_day(text,date) to authenticated;
