-- Run in a test database after applying the payroll cycle configuration.
-- A 6 December redemption belongs to November payroll, paid on 14 December.
do $$
declare cycle_name text; redeemed date := date '2026-12-06'; period_start date;
begin
 select cycle into strict cycle_name from public.ndacc_invite_payroll_policy where id;
 if cycle_name <> 'pay_date' then raise exception 'Expected pay-date cycle'; end if;
 period_start := (date_trunc('month',redeemed) - interval '1 month')::date;
 if period_start <> date '2026-11-01' or (period_start + interval '1 month 13 days')::date <> date '2026-12-14' then
   raise exception 'Unexpected payroll period for December 6 redemption';
 end if;
end $$;
