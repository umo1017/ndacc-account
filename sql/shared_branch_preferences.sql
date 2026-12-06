create table public.ndacc_branch_preferences (
 branch text not null check(branch in ('Eco Botanic','Nusa Bestari')),
 setting_key text not null check(setting_key='settings' or setting_key ~ '^blocks:[0-9]{4}-[0-9]{2}-[0-9]{2}$'),
 value jsonb not null,
 revision integer not null check(revision>0),
 check ((setting_key='settings' and jsonb_typeof(value)='object') or
        (setting_key like 'blocks:%' and jsonb_typeof(value)='array')),
 primary key(branch,setting_key)
);
alter table public.ndacc_branch_preferences enable row level security;
revoke all on public.ndacc_branch_preferences from anon,authenticated,public;
grant select,insert,update on public.ndacc_branch_preferences to authenticated;
create policy branch_preferences_read on public.ndacc_branch_preferences for select to authenticated using (
 public.is_ndacc_admin() or public.ndacc_referral_reviewer(branch) or
 (setting_key like 'blocks:%' and exists(select from public.ndstaff_team_booking_scopes() s where s.branch=ndacc_branch_preferences.branch))
);
create policy branch_preferences_create on public.ndacc_branch_preferences for insert to authenticated with check (
 public.is_ndacc_admin() or public.ndacc_referral_reviewer(branch)
);
create policy branch_preferences_edit on public.ndacc_branch_preferences for update to authenticated using (
 public.is_ndacc_admin() or public.ndacc_referral_reviewer(branch)
) with check (public.is_ndacc_admin() or public.ndacc_referral_reviewer(branch));
