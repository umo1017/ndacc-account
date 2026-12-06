create function public.ndacc_sync_employee_member_name() returns trigger language plpgsql security definer set search_path='' as $$
begin
 update public.nd_pro_beta_member_master m set full_name=new.full_name from public.nd_pro_beta_member_links l where l.beta_customer_id=new.id::text and m.id=l.member_id and m.full_name is distinct from new.full_name;
 return new;
end $$;
revoke all on function public.ndacc_sync_employee_member_name() from public,anon,authenticated;
create trigger ndacc_sync_employee_member_name after update of full_name,person_category on public.nd_pro_beta_customers for each row when(new.person_category='employee') execute function public.ndacc_sync_employee_member_name();
update public.nd_pro_beta_member_master m set full_name=c.full_name from public.nd_pro_beta_customers c join public.nd_pro_beta_member_links l on c.id::text=l.beta_customer_id where c.person_category='employee' and m.id=l.member_id and m.full_name is distinct from c.full_name;