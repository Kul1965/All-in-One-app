-- Link each delivery job to the customer selected on its POS sale.
-- Backwards-compatible: existing jobs keep their current customer snapshots.

alter table public.delivery_jobs
  add column if not exists customer_id uuid;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'delivery_jobs_customer_id_fkey'
      and conrelid = 'public.delivery_jobs'::regclass
  ) then
    alter table public.delivery_jobs
      add constraint delivery_jobs_customer_id_fkey
      foreign key (customer_id) references public.customers(id) on delete set null;
  end if;
end $$;

drop function if exists public.create_delivery_job(uuid, uuid, text, uuid);

create function public.create_delivery_job(
  p_business_id uuid,
  p_sale_id uuid,
  p_delivery_address text,
  p_assigned_to uuid default null,
  p_customer_phone text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $function$
declare
  v_sale public.sales%rowtype;
  v_customer public.customers%rowtype;
  v_customer_id uuid;
  v_customer_name text;
  v_customer_phone text;
  v_delivery_address text;
  v_code text;
  v_id uuid;
begin
  if auth.uid() is null or not public.has_business_permission(p_business_id, 'delivery') then
    raise exception 'Delivery permission required';
  end if;

  select * into v_sale
  from public.sales
  where id = p_sale_id and business_id = p_business_id;

  if not found then
    raise exception 'Bill not found for this business';
  end if;

  v_customer_id := v_sale.customer_id;
  if v_customer_id is not null then
    select * into v_customer
    from public.customers
    where id = v_customer_id and business_id = p_business_id;

    if not found then
      raise exception 'The bill customer does not belong to this business';
    end if;
  end if;

  v_customer_name := coalesce(nullif(trim(v_customer.name), ''), nullif(trim(v_sale.customer_name), ''), 'Walk-in Customer');
  v_customer_phone := coalesce(nullif(trim(p_customer_phone), ''), nullif(trim(v_customer.phone), ''));
  v_delivery_address := coalesce(nullif(trim(p_delivery_address), ''), nullif(trim(v_customer.address), ''));

  if length(coalesce(v_delivery_address, '')) < 5 or length(v_delivery_address) > 1000 then
    raise exception 'Enter a valid delivery address';
  end if;
  if p_assigned_to is null then
    raise exception 'Select delivery staff before creating the job';
  end if;
  if exists (
    select 1 from public.delivery_jobs
    where business_id = p_business_id and sale_id = p_sale_id and status <> 'cancelled'
  ) then
    raise exception 'A delivery job already exists for this bill';
  end if;
  if not exists (
    select 1 from public.business_memberships
    where business_id = p_business_id and user_id = p_assigned_to and status = 'active'
  ) then
    raise exception 'Selected delivery staff is not an active member of this business';
  end if;

  v_code := lpad(floor(random() * 1000000)::int::text, 6, '0');

  insert into public.delivery_jobs (
    business_id, sale_id, customer_id, customer_name, customer_phone,
    delivery_address, assigned_to, status, delivery_code_hash,
    code_expires_at, created_by
  )
  values (
    p_business_id, p_sale_id, v_customer_id, v_customer_name, v_customer_phone,
    v_delivery_address, p_assigned_to, 'assigned',
    encode(extensions.digest(v_code, 'sha256'), 'hex'),
    now() + interval '24 hours', auth.uid()
  )
  returning id into v_id;

  return jsonb_build_object(
    'job_id', v_id,
    'customer_id', v_customer_id,
    'delivery_code', v_code,
    'expires_at', now() + interval '24 hours',
    'status', 'assigned'
  );
end
$function$;

revoke all on function public.create_delivery_job(uuid, uuid, text, uuid, text) from public, anon;
grant execute on function public.create_delivery_job(uuid, uuid, text, uuid, text) to authenticated;
