create table public.ndacc_frontdesk_tasks(
 id uuid primary key, branch text not null check(branch in ('Eco Botanic','Nusa Bestari')), kind text not null check(kind in ('delivery','wait')), customer_id uuid references public.nd_pro_beta_customers, customer_name text not null, address text, description text not null check(length(trim(description)) between 1 and 500), status text not null,created_at timestamptz not null default now(),updated_at timestamptz not null default now(),created_by uuid not null default auth.uid(),
 check((kind='delivery' and customer_id is not null and length(trim(address))>0 and address is not null and status in ('new','pickup','collected','transit','delivered','cancelled','returned')) or (kind='wait' and status in ('waiting','served','cancelled'))));
create index ndacc_frontdesk_branch_tasks on public.ndacc_frontdesk_tasks(branch,kind,created_at);
alter table public.ndacc_frontdesk_tasks enable row level security;
revoke all on public.ndacc_frontdesk_tasks from anon,public,authenticated;
grant select on public.ndacc_frontdesk_tasks to authenticated;
create policy frontdesk_read on public.ndacc_frontdesk_tasks for select to authenticated using(public.nd_pro_beta_is_umo());
create function public.ndacc_frontdesk_save(p_id uuid,p_kind text,p_branch text,p_customer uuid,p_name text,p_detail text,p_next text default null,p_expected text default null) returns void language plpgsql security definer set search_path='' as $$
declare n text;addr text;t public.ndacc_frontdesk_tasks;
begin
 if auth.uid() is null or public.nd_pro_beta_is_umo() is not true then raise exception '需要前台管理权限';end if;
 perform pg_advisory_xact_lock(hashtextextended(p_id::text,111));
 select * into t from public.ndacc_frontdesk_tasks where id=p_id for update;
 if found then
 if t.kind<>p_kind or t.branch<>p_branch then raise exception '记录不符';end if;
 if p_next is null or t.status=p_next then return;end if;
 if t.status is distinct from p_expected or not(case when t.kind='wait' then t.status='waiting' and p_next in ('served','cancelled') else (t.status,p_next) in (('new','pickup'),('pickup','collected'),('collected','transit'),('transit','delivered'),('new','cancelled'),('pickup','cancelled'),('collected','returned'),('transit','returned')) end) then raise exception '状态已变更，请重新读取';end if;
 update public.ndacc_frontdesk_tasks set status=p_next,updated_at=now() where id=p_id;return;
 end if;
 if p_next is not null then raise exception '记录不存在';end if;
 if p_customer is not null then select c.full_name,nullif(concat_ws(' ',nullif(trim(p.address_line1),''),nullif(trim(p.address_line2),''),nullif(trim(p.postcode),''),nullif(trim(p.city),''),nullif(trim(p.state),''),nullif(trim(p.country),'')),'') into strict n,addr from public.nd_pro_beta_customers c left join public.nd_pro_beta_customer_profiles p on p.customer_id=c.id where c.id=p_customer;
 if p_kind='delivery' and not exists(select from public.nd_pro_beta_customer_profiles where customer_id=p_customer and nullif(trim(address_line1),'') is not null) then raise exception '请先在会员资料卡填写配送地址';end if;
 else n:=nullif(trim(p_name),'');end if;
 insert into public.ndacc_frontdesk_tasks(id,branch,kind,customer_id,customer_name,address,description,status) values(p_id,p_branch,p_kind,p_customer,n,case when p_kind='delivery' then addr end,p_detail,case when p_kind='delivery' then 'new' else 'waiting' end);
end $$;
revoke all on function public.ndacc_frontdesk_save(uuid,text,text,uuid,text,text,text,text) from public,anon;grant execute on function public.ndacc_frontdesk_save(uuid,text,text,uuid,text,text,text,text) to authenticated;