insert into public.ndacc_invite_payroll_policy(id,cycle) values(true,'pay_date') on conflict(id) do update set cycle=excluded.cycle;
