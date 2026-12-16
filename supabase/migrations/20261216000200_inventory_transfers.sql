create table if not exists public.inventory_transfers (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete restrict,
  from_warehouse_id uuid not null references public.warehouses(id) on delete restrict,
  to_warehouse_id uuid not null references public.warehouses(id) on delete restrict,
  quantity numeric(14,3) not null check (quantity > 0),
  status text not null default 'pending' check (status in ('pending','approved','rejected','cancelled')),
  notes text,
  requested_by uuid not null references auth.users(id),
  reviewed_by uuid references auth.users(id),
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  constraint inventory_transfers_different_warehouses check (from_warehouse_id <> to_warehouse_id)
);
create index if not exists inventory_transfers_business_created_idx on public.inventory_transfers(business_id,created_at desc);
alter table public.inventory_transfers enable row level security;
drop policy if exists inventory_transfers_select_member on public.inventory_transfers;
create policy inventory_transfers_select_member on public.inventory_transfers for select to authenticated using (public.has_business_permission(business_id,'inventory'));
revoke all on public.inventory_transfers from anon, authenticated;
grant select on public.inventory_transfers to authenticated;

create or replace function public.request_inventory_transfer(
 p_business_id uuid,p_product_id uuid,p_from_warehouse_id uuid,p_to_warehouse_id uuid,p_quantity numeric,p_notes text default null
) returns uuid
language plpgsql security definer set search_path=public,private,extensions
as $$
declare v_id uuid;
begin
 if auth.uid() is null or not public.has_business_permission(p_business_id,'inventory') then raise exception 'Inventory permission required'; end if;
 if not (private.is_platform_admin() or private.has_business_role(p_business_id, array['owner'::business_member_role,'admin'::business_member_role,'manager'::business_member_role])) then raise exception 'Manager permission required'; end if;
 if p_quantity is null or p_quantity<=0 or p_quantity>1000000000 then raise exception 'Enter a valid transfer quantity'; end if;
 if p_from_warehouse_id=p_to_warehouse_id then raise exception 'Choose two different warehouses'; end if;
 if not exists(select 1 from public.products where id=p_product_id and business_id=p_business_id and is_active and track_inventory) then raise exception 'Inventory product not found'; end if;
 if not exists(select 1 from public.warehouses where id=p_from_warehouse_id and business_id=p_business_id and is_active) then raise exception 'Source warehouse is not active'; end if;
 if not exists(select 1 from public.warehouses where id=p_to_warehouse_id and business_id=p_business_id and is_active) then raise exception 'Destination warehouse is not active'; end if;
 insert into public.inventory_transfers(business_id,product_id,from_warehouse_id,to_warehouse_id,quantity,notes,requested_by)
 values(p_business_id,p_product_id,p_from_warehouse_id,p_to_warehouse_id,round(p_quantity,3),nullif(trim(p_notes),''),auth.uid()) returning id into v_id;
 return v_id;
end $$;

create or replace function public.review_inventory_transfer(p_transfer_id uuid,p_approve boolean,p_reason text default null)
returns jsonb
language plpgsql security definer set search_path=public,private,extensions
as $$
declare v public.inventory_transfers%rowtype; v_available numeric;
begin
 if auth.uid() is null then raise exception 'Login required'; end if;
 select * into v from public.inventory_transfers where id=p_transfer_id for update;
 if not found then raise exception 'Transfer request not found'; end if;
 if not public.has_business_permission(v.business_id,'inventory') then raise exception 'Inventory permission required'; end if;
 if not (private.is_platform_admin() or private.has_business_role(v.business_id,array['owner'::business_member_role,'admin'::business_member_role,'manager'::business_member_role])) then raise exception 'Manager permission required'; end if;
 if v.status<>'pending' then raise exception 'This transfer has already been reviewed'; end if;
 if not p_approve then
  update public.inventory_transfers set status='rejected',reviewed_by=auth.uid(),reviewed_at=now(),notes=concat_ws(E'\n',notes,nullif(trim(p_reason),'')) where id=v.id;
  return jsonb_build_object('id',v.id,'status','rejected');
 end if;
 select coalesce(sum(quantity_delta),0) into v_available from public.stock_movements where business_id=v.business_id and product_id=v.product_id and warehouse_id=v.from_warehouse_id;
 if v_available<v.quantity then raise exception 'Insufficient source stock. Available: %, requested: %',v_available,v.quantity; end if;
 insert into public.stock_movements(business_id,product_id,warehouse_id,movement_type,quantity_delta,reference_type,reference_id,notes,created_by)
 values
 (v.business_id,v.product_id,v.from_warehouse_id,'transfer_out',-v.quantity,'inventory_transfer',v.id,'Transfer out',auth.uid()),
 (v.business_id,v.product_id,v.to_warehouse_id,'transfer_in',v.quantity,'inventory_transfer',v.id,'Transfer in',auth.uid());
 update public.inventory_transfers set status='approved',reviewed_by=auth.uid(),reviewed_at=now() where id=v.id;
 return jsonb_build_object('id',v.id,'status','approved','quantity',v.quantity);
end $$;
revoke all on function public.request_inventory_transfer(uuid,uuid,uuid,uuid,numeric,text) from public,anon;
revoke all on function public.review_inventory_transfer(uuid,boolean,text) from public,anon;
grant execute on function public.request_inventory_transfer(uuid,uuid,uuid,uuid,numeric,text) to authenticated;
grant execute on function public.review_inventory_transfer(uuid,boolean,text) to authenticated;
