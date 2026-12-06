CREATE OR REPLACE FUNCTION public.ndacc_validate_invitation_payroll()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v numeric;
begin
 perform pg_advisory_xact_lock(hashtextextended('referral-salary:'||new.employee_id||':'||new.salary_month,0));
 if exists(select from public.ndacc_invitation_disbursements where staff_id=new.employee_id and salary_month=new.salary_month) then
 select coalesce((select value from public.salary_manual_overrides where employee_id=new.employee_id and salary_month=new.salary_month and payroll_type='14' and field='customer_referral'),(select customer_referral from public.employee_salary_monthly where employee_id=new.employee_id and salary_month=new.salary_month)) into v;
 if new.customer_referral is distinct from v or v<(select sum(amount) from public.ndacc_invitation_disbursements where staff_id=new.employee_id and salary_month=new.salary_month) then raise exception '邀请金兑换已更新，请刷新工资表';end if;end if;return new;
end $function$
;
CREATE OR REPLACE FUNCTION public.ndstaff_invitation_cash(p_request uuid DEFAULT NULL::uuid, p_amount numeric DEFAULT NULL::numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare eid bigint:=public.ndstaff_my_employee_id();today date:=(now() at time zone 'Asia/Kuala_Lumpur')::date; m date:=date_trunc('month',today)::date; cycle text;balance numeric; already public.ndacc_invitation_disbursements;ref text:='payroll:'||p_request::text;
begin
 if eid is null or auth.uid() is null then raise exception '请使用自己的员工账号';end if;
 perform pg_advisory_xact_lock(hashtextextended('invitation-payroll:'||eid,0));
 select p.cycle into cycle from public.ndacc_invite_payroll_policy p;
 if cycle='pay_date' and extract(day from today)<=14 then m:=(m-interval '1 month')::date;end if;
 select coalesce(sum(r.commission_amount),0) into balance from public.nd_pro_beta_referral_commission_records r where r.referrer_employee_id=eid and r.referrer_type='STAFF' and r.status='pending' and r.commission_amount>0 and not public.nd_pro_beta_refund_hold_v193(r.order_id) and not public.nd_pro_beta_checkout_void_review_v181(r.order_id);
 select balance-coalesce(sum(d.amount),0) into balance from public.ndacc_invitation_disbursements d where d.staff_id=eid;
 if p_request is null and p_amount is null then return jsonb_build_object('balance',balance,'pay_date',case when cycle is not null then (m+interval '1 month 13 days')::date end);end if;
 if p_request is null or p_amount is null or p_amount<=0 or p_amount<>round(p_amount,2) or p_amount::text in ('NaN','Infinity') then raise exception '金额无效';end if;
 select * into already from public.ndacc_invitation_disbursements where reference=ref;
 if found then if already.staff_id=eid and already.amount=p_amount then return jsonb_build_object('ok',true,'salary_month',already.salary_month);end if;raise exception '兑换编号不符';end if;
 if cycle is null then raise exception '发薪月份规则待确认';end if;
 if p_amount>balance then raise exception '邀请金余额不足';end if;
 perform pg_advisory_xact_lock(hashtextextended('referral-salary:'||eid||':'||m,0));
 if exists(select from public.payroll_commission_snapshot where employee_id=eid and salary_month=m and (confirmed_at is not null or payment_done is true)) then raise exception '这期工资已确认，请联系柜台';end if;
 insert into public.employee_salary_monthly(employee_id,salary_month,customer_referral) values(eid,m,p_amount) on conflict(employee_id,salary_month) do update set customer_referral=coalesce(public.employee_salary_monthly.customer_referral,0)+excluded.customer_referral;
 update public.salary_manual_overrides set value=value+p_amount where employee_id=eid and salary_month=m and payroll_type='14' and field='customer_referral';
 insert into public.ndacc_invitation_disbursements(staff_id,amount,reference,salary_month) values(eid,p_amount,ref,m);
 return jsonb_build_object('ok',true,'salary_month',m);
end $function$
;
drop trigger ndacc_validate_invitation_payroll on public.payroll_commission_snapshot;
create trigger ndacc_validate_invitation_payroll before insert or update of confirmed_at,customer_referral on public.payroll_commission_snapshot for each row execute function public.ndacc_validate_invitation_payroll();

create function public.ndacc_apply_timed_invite(e bigint,m date,delta numeric) returns void language plpgsql security definer set search_path='' as $$
begin
 if delta=0 then return;end if;
 perform pg_advisory_xact_lock(hashtextextended('referral-salary:'||e||':'||m,0));
 if exists(select from public.payroll_commission_snapshot where employee_id=e and salary_month=m and (confirmed_at is not null or payment_done is true)) then raise exception '本期 14 号工资已确认，请先核对调整';end if;
 insert into public.employee_salary_monthly(employee_id,salary_month,staff_referral) values(e,m,delta) on conflict(employee_id,salary_month) do update set staff_referral=coalesce(public.employee_salary_monthly.staff_referral,0)+delta;
 update public.salary_manual_overrides set value=value+delta where employee_id=e and salary_month=m and payroll_type='14' and field='staff_referral';
end $$;
revoke all on function public.ndacc_apply_timed_invite(bigint,date,numeric) from public,anon,authenticated;
create function public.ndacc_post_timed_invite() returns trigger language plpgsql security definer set search_path='' as $$
declare old_amt numeric:=0;new_amt numeric:=0;
begin
 if tg_op<>'INSERT' and old.commission_type='staff_referral' and old.calculation_method='duration' and old.status='confirmed' then old_amt:=old.commission_amount;end if;
 if tg_op<>'DELETE' and new.commission_type='staff_referral' and new.calculation_method='duration' and new.status='confirmed' then new_amt:=new.commission_amount;end if;
 if tg_op='UPDATE' and new.employee_id=old.employee_id and new.salary_month=old.salary_month then
 perform public.ndacc_apply_timed_invite(new.employee_id,new.salary_month,new_amt-old_amt);
 else
 if old_amt<>0 then perform public.ndacc_apply_timed_invite(old.employee_id,old.salary_month,-old_amt);end if;
 if new_amt<>0 then perform public.ndacc_apply_timed_invite(new.employee_id,new.salary_month,new_amt);end if;
 end if;
 return null;
end $$;
revoke all on function public.ndacc_post_timed_invite() from public,anon,authenticated;
create trigger ndacc_post_timed_invite after insert or update or delete on public.ndstaff_commission_entries for each row execute function public.ndacc_post_timed_invite();
create function public.ndacc_check_timed_invite_snapshot() returns trigger language plpgsql security definer set search_path='' as $$
declare expected numeric;total numeric;
begin
 perform pg_advisory_xact_lock(hashtextextended('referral-salary:'||new.employee_id||':'||new.salary_month,0));
 select coalesce(sum(commission_amount),0) into total from public.ndstaff_commission_entries where employee_id=new.employee_id and salary_month=new.salary_month and commission_type='staff_referral' and calculation_method='duration' and status='confirmed';
 if total>0 then
 select coalesce((select value from public.salary_manual_overrides where employee_id=new.employee_id and salary_month=new.salary_month and payroll_type='14' and field='staff_referral'),(select staff_referral from public.employee_salary_monthly where employee_id=new.employee_id and salary_month=new.salary_month)) into expected;
 if new.staff_referral is distinct from expected or expected<total then raise exception '请刷新 Staff Referral 后确认工资';end if;end if;return new;
end $$;
revoke all on function public.ndacc_check_timed_invite_snapshot() from public,anon,authenticated;
create trigger ndacc_check_timed_invite_snapshot before insert or update of confirmed_at,staff_referral on public.payroll_commission_snapshot for each row execute function public.ndacc_check_timed_invite_snapshot();
