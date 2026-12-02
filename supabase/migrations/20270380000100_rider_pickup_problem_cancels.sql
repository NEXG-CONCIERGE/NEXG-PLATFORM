-- A rider who reports a problem at the pickup ends the order there (owner,
-- 1 Dec 2026: "when I upload it doesn't consider it as me saying I have found
-- a problem and should close it"; asked what should happen to the order:
-- "Cancel the order").
--
-- Until now a pickup problem opened an incident and nothing else: the job
-- stayed with the rider, who could only wait for live operations.
--
-- public.rpc_rider_pickup_problem(order, reason, details, photos): the
-- assigned rider, before pickup (placed, confirmed, preparing or ready),
-- says what stops collection. In one step:
--   * the order is cancelled (reason rider_pickup_problem, the rider's reason
--     as the note), its dispatch job cancelled and open offers withdrawn. The
--     job trigger (dispatch.tg_job_trip_presence) puts the rider back online,
--     or offline if they asked to stop after this trip;
--   * an order event says it was cancelled at the pickup, so the shop and the
--     customer are told as for any cancellation;
--   * live operations get an incident (kind other, major) with the reason, the
--     details, the photos and, when the customer paid real money, the refund
--     owed. The refund is issued from the order, as for every cancellation:
--     nothing here moves money. A test-paid order says so instead.
-- Photos must be the rider's own uploads for this order (fn_rider_proof_ok).
-- After pickup the parcel is with the rider, so this refuses and points to
-- "Can't deliver it?" (rpc_rider_disposal_request). Sending it again after it
-- went through answers the same and changes nothing.
--
-- Rollback: drop function public.rpc_rider_pickup_problem(uuid, text, text, text[]);
-- delete from audit.action_registry where action = 'order.rider_pickup_problem'.

insert into audit.action_registry
  (action, module, default_severity, needs_review, two_person, money, description)
values
  ('order.rider_pickup_problem', 'orders', 'high', false, false, true,
   'A rider reported a problem at the pickup and the order was cancelled')
on conflict (action) do nothing;

create or replace function public.rpc_rider_pickup_problem(
  p_order_id uuid,
  p_reason text,
  p_details text,
  p_photo_paths text[] default '{}'
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_rider uuid := dispatch.maps_rider_actor();
  o public.order;
  j dispatch.job;
  v_reason text := left(nullif(btrim(coalesce(p_reason, '')), ''), 200);
  v_details text := nullif(btrim(coalesce(p_details, '')), '');
  v_photos text[] := coalesce(p_photo_paths, '{}');
  v_path text;
  v_paid boolean;
  v_test boolean;
  v_money text;
  v_incident public.incident;
begin
  select * into o from public.order where id = p_order_id for update;
  if o.id is null or o.rider_id is distinct from v_rider then
    raise exception 'This order is not assigned to you.' using errcode = 'P0002';
  end if;

  /* Already done by this rider: the same answer, nothing changed. */
  if o.stage = 'cancelled' and o.cancel_reason_code = 'rider_pickup_problem' then
    return jsonb_build_object('ok', true, 'order_id', o.id, 'stage', o.stage, 'already', true,
      'message', 'This order is already cancelled. You are free for the next delivery.');
  end if;

  select * into j from dispatch.job jb
   where jb.order_id = o.id and jb.assigned_rider_id = v_rider
     and jb.state in ('assigned', 'manual_assigned') and jb.ended_at is null
   for update;
  if j.id is null then
    raise exception 'This order is not assigned to you.' using errcode = 'P0002';
  end if;

  if o.stage not in ('placed', 'confirmed', 'preparing', 'ready') then
    raise exception 'You already have the order. Use "Can''t deliver it?" instead.'
      using errcode = '22023', hint = 'picked_up';
  end if;
  if v_reason is null then
    raise exception 'Choose what is stopping collection.' using errcode = '22023', hint = 'reason_required';
  end if;
  if length(coalesce(v_details, '')) < 10 then
    raise exception 'Add a little more detail for live operations.' using errcode = '22023', hint = 'details_required';
  end if;
  if length(v_details) > 2000 then
    raise exception 'Keep the details under 2,000 characters.' using errcode = '22023', hint = 'details_too_long';
  end if;
  if coalesce(array_length(v_photos, 1), 0) > 6 then
    raise exception 'Send up to 6 photos.' using errcode = '22023', hint = 'too_many_photos';
  end if;
  foreach v_path in array v_photos loop
    if not public.fn_rider_proof_ok(v_path, v_rider, o.id) then
      raise exception 'Upload the photo again, then send.' using errcode = '22023', hint = 'photo_not_found';
    end if;
  end loop;

  v_test := exists (select 1 from public.payment p where p.order_id = o.id and p.is_test);
  v_paid := o.payment_status in ('paid', 'collected', 'partially_refunded')
         or exists (select 1 from public.payment p where p.order_id = o.id and p.state = 'paid');
  v_money := case
    when v_test then 'Test-paid order: nothing to refund.'
    when v_paid then 'The customer paid KES ' || (o.total_cents / 100)::text || '. Refund it from the order.'
    else 'The customer had not paid.' end;

  /* A payment still waiting is abandoned, as when the customer cancels. */
  update public.payment
     set state = 'abandoned', updated_at = now(),
         failure_reason = coalesce(failure_reason, 'order cancelled at the pickup')
   where order_id = o.id and state in ('pending', 'authorised', 'failed');

  update public.order
     -- cancelled_by names a staff member; the reason code says it was the rider at the pickup.
     set stage = 'cancelled', cancelled_at = now(),
         cancel_reason_code = 'rider_pickup_problem', cancel_note = v_reason
   where id = o.id;

  update dispatch.job
     set state = 'cancelled', ended_at = now(), end_reason = 'rider_pickup_problem'
   where order_id = o.id and state not in ('completed', 'cancelled');
  update dispatch.offer set outcome = 'withdrawn', responded_at = now()
   where outcome = 'pending'
     and job_id in (select id from dispatch.job where order_id = o.id);

  insert into public.order_event (order_id, kind, title, detail, payload, actor_type, actor_id)
  values (o.id, 'cancelled', 'Cancelled at the pickup',
          'The rider could not collect it: ' || v_reason,
          jsonb_build_object('by', 'rider', 'reason', v_reason, 'photos', to_jsonb(v_photos)),
          'rider', v_rider);

  v_incident := public.rpc_incident_open(
    'other'::public.incident_kind, v_rider,
    left(concat_ws(E'\n',
      'Pickup problem, order cancelled by the rider: ' || v_reason,
      v_details,
      case when coalesce(array_length(v_photos, 1), 0) > 0
           then 'Photos: ' || array_to_string(v_photos, ', ') end,
      v_money), 4000),
    'major'::public.incident_severity, o.reference, 'rider');

  perform audit.log(
    p_actor_type => 'rider'::public.actor_type, p_actor_id => v_rider,
    p_module => 'orders', p_action => 'order.rider_pickup_problem',
    p_target_type => 'order', p_target_id => o.id, p_target_label => o.reference,
    p_reason => v_reason, p_city_id => o.city_id, p_severity => 'high'::public.audit_severity,
    p_before => jsonb_build_object('stage', o.stage),
    p_after => jsonb_build_object('stage', 'cancelled', 'incident_id', v_incident.id,
      'guest_paid', v_paid, 'test', v_test, 'amount_cents', o.total_cents));

  return jsonb_build_object('ok', true, 'order_id', o.id, 'stage', 'cancelled',
    'incidentId', v_incident.id,
    'message', 'Order cancelled. Live operations have your report'
      || case when v_paid and not v_test then ' and will refund the customer' else '' end
      || '. You are free for the next delivery.');
end;
$$;

comment on function public.rpc_rider_pickup_problem(uuid, text, text, text[]) is
  'The assigned rider, before pickup, reports what stops collection: the order is cancelled, the rider freed and live operations get an incident with the refund owed (20270380000100).';
revoke execute on function public.rpc_rider_pickup_problem(uuid, text, text, text[]) from public, anon;
grant execute on function public.rpc_rider_pickup_problem(uuid, text, text, text[]) to authenticated;
