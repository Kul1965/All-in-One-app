-- Allow business admins to advance delivery workflow from the central Order Page.
-- OTP verification remains restricted to the assigned rider/customer handover flow.
create or replace function public.admin_advance_delivery_job(
  p_job_id uuid,
  p_next_status text
)
returns boolean
language plpgsql
security definer
set search_path = public, private
as $function$
declare
  v_job public.delivery_jobs%rowtype;
  v_message text;
begin
  if auth.uid() is null then raise exception 'Sign in required'; end if;
  select * into v_job from public.delivery_jobs where id=p_job_id for update;
  if not found then raise exception 'Delivery job not found'; end if;
  if not public.has_business_permission(v_job.business_id, 'delivery') then
    raise exception 'Delivery permission required';
  end if;

  if (v_job.status in ('pending','assigned') and p_next_status = 'accepted') then
    v_message := '✅ The business has confirmed the delivery assignment.';
  elsif (v_job.status = 'accepted' and p_next_status = 'picked_up') then
    v_message := '📦 Your order has been marked as packed and picked up.';
  elsif (v_job.status = 'picked_up' and p_next_status = 'out_for_delivery') then
    v_message := '🛵 Your order is out for delivery. Please keep your delivery code ready.';
  else
    raise exception 'Invalid delivery status transition';
  end if;

  update public.delivery_jobs
  set status = p_next_status,
      accepted_at = case when p_next_status = 'accepted' then now() else accepted_at end,
      picked_up_at = case when p_next_status = 'picked_up' then now() else picked_up_at end,
      dispatched_at = case when p_next_status = 'out_for_delivery' then now() else dispatched_at end,
      updated_at = now()
  where id = p_job_id;

  perform private.notify_delivery_customer(p_job_id, v_message);
  return true;
end
$function$;
revoke all on function public.admin_advance_delivery_job(uuid, text) from public, anon;
grant execute on function public.admin_advance_delivery_job(uuid, text) to authenticated;
