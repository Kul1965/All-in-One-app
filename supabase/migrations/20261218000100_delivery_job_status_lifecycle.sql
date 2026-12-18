-- Keep delivery_jobs status constraint aligned with the rider workflow.
-- Online orders start as pending, admin assignment sets assigned,
-- rider acceptance/pickup advance through accepted and picked_up,
-- dispatch sets out_for_delivery, and OTP confirmation sets delivered.
alter table public.delivery_jobs
  drop constraint if exists delivery_jobs_status_check;

alter table public.delivery_jobs
  add constraint delivery_jobs_status_check
  check (
    status = any (
      array[
        'pending'::text,
        'assigned'::text,
        'accepted'::text,
        'picked_up'::text,
        'out_for_delivery'::text,
        'delivered'::text,
        'cancelled'::text
      ]
    )
  );
