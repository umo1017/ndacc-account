create or replace function public.ndacc_report_day_window(p_branch text,p_business_date date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare w jsonb;
begin
  if not coalesce(public.nd_pro_beta_is_umo(), false) then
    raise exception 'Access denied' using errcode='42501';
  end if;
  w := public.nd_pro_beta_branch_day_window_v165(p_branch,p_business_date);
  return jsonb_build_object('actual_open',w->'actual_open','cutoff_end',w->'default_cutoff');
end;
$$;
revoke all on function public.ndacc_report_day_window(text,date) from public, anon;
grant execute on function public.ndacc_report_day_window(text,date) to authenticated;
