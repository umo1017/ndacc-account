-- Existing rows retain their previous roster selection until explicitly changed.
alter table public.employees add column cleaning_roster_enabled boolean;
alter table public.employees alter column cleaning_roster_enabled set default true;

create function public.nd_cleaning_reset_on_rehire() returns trigger
language plpgsql set search_path = '' as $$
begin
  if (old.last_working_date < (now() at time zone 'Asia/Kuala_Lumpur')::date
      and (new.last_working_date is null or new.last_working_date >= (now() at time zone 'Asia/Kuala_Lumpur')::date))
     or (old.nd_archived_at is not null and new.nd_archived_at is null) then
    new.cleaning_roster_enabled := true;
  end if;
  return new;
end
$$;

create trigger nd_cleaning_reset_on_rehire before update of last_working_date, nd_archived_at
on public.employees for each row execute function public.nd_cleaning_reset_on_rehire();
