alter table public.restaurant_order_items
  add column if not exists tax_rate numeric not null default 0;

create or replace function public.enqueue_online_food_sale_item()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_sale public.sales%rowtype;
  v_customer public.customers%rowtype;
  v_menu public.restaurant_menu_items%rowtype;
  v_order_id uuid;
  v_note text;
begin
  select * into v_sale
  from public.sales
  where id = new.sale_id and business_id = new.business_id
    and order_source = 'online_store';
  if not found then return new; end if;

  select * into v_menu
  from public.restaurant_menu_items
  where business_id = new.business_id and product_id = new.product_id
    and is_available = true
  order by created_at, id limit 1;
  if not found then return new; end if;

  select * into v_customer
  from public.customers
  where id = v_sale.customer_id and business_id = v_sale.business_id;

  v_note := 'Online order ' || v_sale.invoice_number;
  if coalesce(trim(v_customer.address), '') <> '' then
    v_note := v_note || E'\nDelivery address: ' || trim(v_customer.address);
  end if;

  insert into public.restaurant_orders(
    business_id, order_type, customer_name, customer_phone,
    status, subtotal, tax_amount, total, notes, created_by, source_sale_id
  )
  values(
    new.business_id, 'delivery',
    coalesce(v_sale.customer_name, v_customer.name, 'Online customer'),
    v_customer.phone, 'placed', 0, 0, 0, v_note, v_sale.created_by, v_sale.id
  )
  on conflict (source_sale_id) where source_sale_id is not null
  do update set updated_at = now()
  returning id into v_order_id;

  insert into public.restaurant_order_items(
    business_id, order_id, menu_item_id, item_name,
    quantity, unit_price, line_total, source_sale_item_id, tax_rate
  )
  values(
    new.business_id, v_order_id, v_menu.id, new.product_name,
    new.quantity, new.unit_price, new.line_total, new.id, coalesce(new.tax_rate, 0)
  )
  on conflict (source_sale_item_id) where source_sale_item_id is not null
  do nothing;

  update public.restaurant_orders ro
  set subtotal = coalesce(x.subtotal, 0),
      tax_amount = coalesce(x.tax_amount, 0),
      total = coalesce(x.total, 0),
      updated_at = now()
  from (
    select coalesce(sum(soi.line_total),0) as subtotal,
           coalesce(sum(round(soi.line_total * soi.tax_rate / 100, 2)),0) as tax_amount,
           coalesce(sum(soi.line_total + round(soi.line_total * soi.tax_rate / 100, 2)),0) as total
    from public.restaurant_order_items soi
    where soi.order_id = v_order_id
  ) x
  where ro.id = v_order_id;

  return new;
end;
$function$;
