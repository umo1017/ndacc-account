alter table public.nd_pro_beta_customers add column employee_account_id bigint unique references public.employees(id);
alter table public.nd_pro_beta_customers alter column created_by drop not null;
alter table public.nd_pro_beta_customers add constraint nd_customer_creator_or_employee check(created_by is not null or employee_account_id is not null);
create function public.ndacc_employee_card_name(p_name text) returns text language sql immutable set search_path='' as $$select 'ND-'||trim(regexp_replace(trim(p_name),'^(nd\s*[-–—]\s*)+','','i'))$$;
create function public.ndacc_employee_card_format() returns trigger language plpgsql set search_path='' as $$
begin
 if tg_op='UPDATE' and old.employee_account_id is not null and new.employee_account_id is distinct from old.employee_account_id then raise exception '员工会员关联已固定';end if;
 if new.employee_account_id is not null or new.person_category='employee' or (new.person_category is distinct from 'partner' and new.full_name ~* '^\s*nd\s*[-–—]') then new.full_name:=public.ndacc_employee_card_name(new.full_name);new.person_category:='employee';end if;
 return new;
end $$;
create trigger nd_employee_card_format before insert or update on public.nd_pro_beta_customers for each row execute function public.ndacc_employee_card_format();
create function public.ndacc_sync_employee_card(eid bigint) returns text language plpgsql security definer set search_path='' as $$
declare e public.employees; c public.nd_pro_beta_customers; email_key text; ph text; ids uuid[]; mids bigint[]; mid bigint; code text; display_name text;
begin
 select * into strict e from public.employees where id=eid for update;
 select lower(trim(coalesce(nullif(trim(e.email),''),u.email))) into email_key from (select 1) seed left join public.ndstaff_accounts a on a.employee_id=eid left join auth.users u on u.id=a.user_id;
 ph:=public.nd_pro_beta_normalize_phone(e.phone);
 display_name:=public.ndacc_employee_card_name(coalesce(nullif(trim(e.nickname),''),e.name));
 perform pg_advisory_xact_lock(612107);
 select * into c from public.nd_pro_beta_customers where employee_account_id=eid for update;
 if email_key is not null and exists(select from public.employees other where other.id<>eid and lower(trim(other.email))=email_key) then return 'email_conflict';end if;
 if c.id is null then
 select array_agg(id) into ids from public.nd_pro_beta_customers x where (email_key is not null and lower(trim(x.email))=email_key) or (ph is not null and length(ph)>=8 and ph=public.nd_pro_beta_normalize_phone(x.phone) and (x.person_category='employee' or x.full_name ~* '^\s*nd\s*[-–—]') and not exists(select from public.employees other where other.id<>eid and public.nd_pro_beta_normalize_phone(other.phone)=ph));
 if cardinality(ids)>1 then return 'multiple_profiles';end if;
 if ids is not null then select * into c from public.nd_pro_beta_customers where id=ids[1] for update;
 if c.employee_account_id is not null or (email_key is not null and nullif(trim(c.email),'') is not null and lower(trim(c.email))<>email_key) then return 'profile_conflict';end if;
 elsif email_key is null then return 'email_missing';
 elsif exists(select from public.nd_pro_beta_customers x where (length(ph)>=8 and public.nd_pro_beta_normalize_phone(x.phone)=ph) or (x.full_name ~* '^\s*nd\s*[-–—]' and lower(public.ndacc_employee_card_name(x.full_name))=lower(display_name))) then return 'existing_profile_needs_link';
 end if;
 end if;
 if c.id is not null then select member_id into mid from public.nd_pro_beta_member_links where beta_customer_id=c.id::text;
 if exists(select from public.nd_pro_beta_customers x where x.id<>c.id and email_key is not null and lower(trim(x.email))=email_key) then return 'email_conflict';end if;
 end if;
 if mid is null and length(ph)>=8 then
 select array_agg(m.id) into mids from public.nd_pro_beta_member_master m where m.phone_normalized=ph;
 if mids is not null then return 'existing_member_needs_link';end if;
 end if;
 if c.id is null then insert into public.nd_pro_beta_customers(full_name,email,phone,employee_account_id,person_category) values(display_name,email_key,e.phone,eid,'employee') returning * into c;
 else update public.nd_pro_beta_customers set employee_account_id=eid,person_category='employee',full_name=display_name,email=coalesce(email_key,email) where id=c.id;end if;
 if mid is null then select member_code into code from public.nd_pro_beta_customer_profiles where customer_id=c.id;
 insert into public.nd_pro_beta_member_master(full_name,phone,member_code) values(display_name,c.phone,code) returning id into mid;
 insert into public.nd_pro_beta_member_links(member_id,beta_customer_id,linked_by) values(mid,c.id::text,auth.uid());
 else update public.nd_pro_beta_member_master set full_name=display_name where id=mid and full_name is distinct from display_name;end if;
 return 'linked';
end $$;
revoke all on function public.ndacc_sync_employee_card(bigint) from public,anon,authenticated;
create function public.ndacc_employee_card_event() returns trigger language plpgsql security definer set search_path='' as $$
begin if tg_table_name='employees' then perform public.ndacc_sync_employee_card(new.id);else perform public.ndacc_sync_employee_card(new.employee_id);end if;return new;end $$;
revoke all on function public.ndacc_employee_card_event() from public,anon,authenticated;
create trigger ndacc_employee_card_registration after insert or update of email,name,nickname,phone on public.employees for each row execute function public.ndacc_employee_card_event();
create trigger ndacc_employee_card_staff_login after insert or update of user_id on public.ndstaff_accounts for each row execute function public.ndacc_employee_card_event();
select public.ndacc_sync_employee_card(id) from public.employees order by id;
update public.nd_pro_beta_customers set full_name=public.ndacc_employee_card_name(full_name),person_category='employee' where person_category='employee' or (person_category is distinct from 'partner' and full_name ~* '^\s*nd\s*[-–—]');
create or replace function public.ndacc_invite_profile(p_member bigint) returns table(is_staff boolean,employee_id bigint) language sql stable set search_path='' as $$
select coalesce(bool_or(c.person_category='employee' or c.employee_account_id is not null or (c.person_category is distinct from 'partner' and c.full_name ~* '^\s*nd\s*[-–—]')),false),max(c.employee_account_id)
from public.nd_pro_beta_member_links l join public.nd_pro_beta_customers c on c.id::text=l.beta_customer_id where l.member_id=p_member
$$;
create function public.ndacc_link_employee_membership(p_customer uuid,p_employee bigint default null) returns jsonb language plpgsql security definer set search_path='' as $$
declare c public.nd_pro_beta_customers; e public.employees; outcome text;
begin
 if auth.uid() is null or public.nd_pro_beta_is_umo() is not true then raise exception '需要会员管理权限';end if;
 if p_employee is null then return (select coalesce(jsonb_agg(jsonb_build_object('id',e.id,'name',coalesce(nullif(trim(e.nickname),''),e.name),'outlet',e.outlet) order by e.name),'[]') from public.employees e where not exists(select from public.nd_pro_beta_customers x where x.employee_account_id=e.id));end if;
 select * into strict e from public.employees where id=p_employee for update;
 perform pg_advisory_xact_lock(612107);
 select * into strict c from public.nd_pro_beta_customers where id=p_customer for update;
 if c.employee_account_id is not null and c.employee_account_id<>e.id then raise exception '资料已关联其他员工';end if;
 if exists(select from public.nd_pro_beta_customers where employee_account_id=e.id and id<>c.id) then raise exception '员工已有另一份会员资料';end if;
 if nullif(trim(e.email),'') is not null and nullif(trim(c.email),'') is not null and lower(trim(e.email))<>lower(trim(c.email)) then raise exception '两份资料的邮箱不同';end if;
 update public.nd_pro_beta_customers set employee_account_id=e.id,person_category='employee' where id=c.id;
 outcome:=public.ndacc_sync_employee_card(e.id);
 if outcome<>'linked' then raise exception '无法唯一关联会员资料 (%)',outcome;end if;return '{"ok":true}'::jsonb;
end $$;
revoke all on function public.ndacc_link_employee_membership(uuid,bigint) from public,anon;
grant execute on function public.ndacc_link_employee_membership(uuid,bigint) to authenticated;
create function public.ndacc_match_existing_employee_card() returns trigger language plpgsql security definer set search_path='' as $$
declare ids bigint[];
begin
 if new.employee_account_id is null and new.person_category='employee' then
 select array_agg(e.id) into ids from public.employees e where (nullif(trim(new.email),'') is not null and lower(trim(e.email))=lower(trim(new.email))) or (length(public.nd_pro_beta_normalize_phone(new.phone))>=8 and public.nd_pro_beta_normalize_phone(e.phone)=public.nd_pro_beta_normalize_phone(new.phone));
 if cardinality(ids)=1 then perform public.ndacc_sync_employee_card(ids[1]);end if;
 end if;return new;
end $$;
revoke all on function public.ndacc_match_existing_employee_card() from public,anon,authenticated;
create trigger ndacc_match_existing_employee_card after insert or update of email,person_category,phone on public.nd_pro_beta_customers for each row when(new.employee_account_id is null and new.person_category='employee') execute function public.ndacc_match_existing_employee_card();