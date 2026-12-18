create table if not exists public.audit_logs (
  id uuid primary key default gen_random_uuid(),
  business_id uuid null references public.businesses(id) on delete set null,
  actor_user_id uuid null,
  action text not null check (action in ('INSERT','UPDATE','DELETE')),
  table_name text not null,
  record_id text,
  old_data jsonb,
  new_data jsonb,
  created_at timestamptz not null default now()
);
create index if not exists audit_logs_business_created_idx on public.audit_logs (business_id, created_at desc);
create index if not exists audit_logs_created_idx on public.audit_logs (created_at desc);
alter table public.audit_logs enable row level security;
revoke all on public.audit_logs from anon, authenticated;
grant select on public.audit_logs to authenticated;
drop policy if exists audit_logs_select_authorized on public.audit_logs;
create policy audit_logs_select_authorized on public.audit_logs for select to authenticated
using (private.is_platform_admin() or (business_id is not null and private.has_business_role(business_id,array['owner','admin']::public.business_member_role[])));
create or replace function public.capture_audit_log()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  v_old jsonb := null; v_new jsonb := null; v_row jsonb; v_business_id uuid; v_record_id text;
begin
  if tg_op in ('UPDATE','DELETE') then
    v_old := to_jsonb(old) - array['settings','password','token','secret','payment_reference','phone','customer_phone','address','delivery_address','delivery_code_hash','auth_email','email','contact_email'];
    v_row := to_jsonb(old);
  end if;
  if tg_op in ('INSERT','UPDATE') then
    v_new := to_jsonb(new) - array['settings','password','token','secret','payment_reference','phone','customer_phone','address','delivery_address','delivery_code_hash','auth_email','email','contact_email'];
    v_row := to_jsonb(new);
  end if;
  v_business_id := nullif(v_row->>'business_id','')::uuid;
  if v_business_id is null and tg_table_name = 'businesses' then v_business_id := nullif(v_row->>'id','')::uuid; end if;
  v_record_id := v_row->>'id';
  insert into public.audit_logs (business_id,actor_user_id,action,table_name,record_id,old_data,new_data)
  values (v_business_id,auth.uid(),tg_op,tg_table_name,v_record_id,v_old,v_new);
  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;
revoke all on function public.capture_audit_log() from public, anon, authenticated;
do $$
declare t text;
begin
  foreach t in array array['businesses','business_memberships','business_settings','branches','products','sales','purchase_orders','stock_movements','delivery_jobs']
  loop
    if to_regclass('public.' || t) is not null then
      execute format('drop trigger if exists audit_log_capture on public.%I',t);
      execute format('create trigger audit_log_capture after insert or update or delete on public.%I for each row execute function public.capture_audit_log()',t);
    end if;
  end loop;
end;
$$;