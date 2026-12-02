-- A rider who reports a problem at the pickup cancels the order there: the
-- rider is freed, live operations get the report with the refund owed, and
-- nothing moves money (20270380000100).

begin;
create extension if not exists pgtap with schema extensions;
select plan(18);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, is_anonymous, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', 'c2750000-0000-4000-8000-000000000001',
   'authenticated', 'authenticated', 'ridera275@example.test', now(), false, now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'c2750000-0000-4000-8000-000000000002',
   'authenticated', 'authenticated', 'riderb275@example.test', now(), false, now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'c2750000-0000-4000-8000-000000000003',
   'authenticated', 'authenticated', 'riderc275@example.test', now(), false, now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'c2750000-0000-4000-8000-000000000004',
   'authenticated', 'authenticated', null, null, true, now(), now());

create temp table t (k text primary key, v text);
insert into t values ('nbo', (select id::text from public.city where slug = 'nairobi'));

insert into public.guest (id, user_id, phone, name)
values ('c2750000-0000-4000-8000-000000000011', 'c2750000-0000-4000-8000-000000000004',
        '+254700027501', '[Guest 275]');

insert into public.merchant (id, legal_name, trading_name, category, contact_name,
                             contact_phone, contact_email, city_id, status,
                             explore_visible, accepting_orders, went_live_at)
values ('c2750000-0000-4000-8000-00000000000a', '[Legal 275] Ltd', '[Shop 275]', 'restaurant',
        '[Contact]', '+254700027500', 'shop275@example.test',
        (select v::uuid from t where k = 'nbo'), 'live', true, true, now() - interval '60 days');
insert into public.merchant_branch (id, merchant_id, name, address_text, is_primary, latitude, longitude)
values ('c2750000-0000-4000-8000-0000000000b0', 'c2750000-0000-4000-8000-00000000000a',
        'Main', '[Address 275]', true, -1.2921, 36.8219);

-- A: has one order, waiting at the shop. B: another rider. C: one collected, one unpaid, one test-paid.
insert into public.rider (id, user_id, first_name, last_name, phone, city_id, vehicle, plate_no,
                          status, presence, activated_at)
select v.id::uuid, v.uid::uuid, '[Rider]', v.n, v.phone, (select v::uuid from t where k = 'nbo'),
       'motorbike', '[P275' || v.n || ']', 'active', 'online', now()
  from (values
    ('c2750000-0000-4000-8000-000000000031', 'c2750000-0000-4000-8000-000000000001', 'A', '+254700027511'),
    ('c2750000-0000-4000-8000-000000000032', 'c2750000-0000-4000-8000-000000000002', 'B', '+254700027512'),
    ('c2750000-0000-4000-8000-000000000033', 'c2750000-0000-4000-8000-000000000003', 'C', '+254700027513'))
    v (id, uid, n, phone);

insert into public.order (id, reference, guest_id, merchant_id, branch_id, city_id, channel,
  dropoff_label, dropoff_point, stage, picked_up_at, payment_method, payment_status,
  subtotal_cents, delivery_fee_cents, service_fee_cents, total_cents, currency, rider_id)
select v.id::uuid, v.ref, 'c2750000-0000-4000-8000-000000000011',
       'c2750000-0000-4000-8000-00000000000a', 'c2750000-0000-4000-8000-0000000000b0',
       (select v::uuid from t where k = 'nbo'), 'web', '[Guest estate]',
       extensions.st_setsrid(extensions.st_makepoint(36.80, -1.30), 4326)::extensions.geography,
       v.stage::public.order_stage, case when v.stage = 'picked_up' then now() end,
       v.method::public.order_payment_method, v.status::public.order_payment_status,
       50000, 10000, 2500, 62500, 'KES', v.rider::uuid
  from (values
    ('c2750000-0000-4000-8000-0000000000f1', 'PICKUP-275-A', 'ready', 'mpesa_stk', 'paid', 'c2750000-0000-4000-8000-000000000031'),
    ('c2750000-0000-4000-8000-0000000000f2', 'PICKUP-275-B', 'picked_up', 'mpesa_stk', 'paid', 'c2750000-0000-4000-8000-000000000033'),
    ('c2750000-0000-4000-8000-0000000000f3', 'PICKUP-275-C', 'preparing', 'mpesa_stk', 'pending', 'c2750000-0000-4000-8000-000000000033'),
    ('c2750000-0000-4000-8000-0000000000f4', 'PICKUP-275-D', 'ready', 'card', 'paid', 'c2750000-0000-4000-8000-000000000033'))
    v (id, ref, stage, method, status, rider);

insert into public.payment (reference, intent, order_id, city_id, amount_cents, currency, created_via,
  provider, provider_ref, is_test, state, paid_at)
select 'NXP-' || v.ref, 'order', v.id::uuid, (select v::uuid from t where k = 'nbo'), 62500, 'KES',
       'guest_checkout', 'paystack', v.ref, v.test, v.state::public.payment_state, case when v.state = 'paid' then now() end
  from (values
    ('c2750000-0000-4000-8000-0000000000f3', 'PICKUP-275-C', false, 'pending'),
    ('c2750000-0000-4000-8000-0000000000f4', 'PICKUP-275-D', true, 'paid')) v (id, ref, test, state);

insert into dispatch.job (order_id, city_id, pickup_label, dropoff_label, distance_km, route_source, state,
                          assigned_rider_id, assigned_at)
select o.id, o.city_id, '[Shop 275]', '[Guest estate]', 5, 'google', 'assigned', o.rider_id, now()
  from public.order o where o.reference like 'PICKUP-275-%';

create function pg_temp.as_user(p_uid text) returns void language sql as $$
  select set_config('request.jwt.claims', jsonb_build_object(
    'sub', p_uid, 'role', 'authenticated', 'is_anonymous', false)::text, true)
$$;

create function pg_temp.hint_of(p_sql text) returns text language plpgsql as $$
declare v_hint text;
begin
  execute p_sql;
  return 'done';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint;
  return coalesce(nullif(v_hint, ''), sqlerrm);
end
$$;

/* What an upload to the rider-proof bucket leaves behind. */
insert into storage.objects (bucket_id, name, owner)
values ('rider-proof', 'c2750000-0000-4000-8000-000000000031/c2750000-0000-4000-8000-0000000000f1/issue-a.jpg',
        'c2750000-0000-4000-8000-000000000001');

grant select on t to authenticated;
set local role authenticated;

-- ═══════════════════════════════════════════════ only the assigned rider, only before pickup

select pg_temp.as_user('c2750000-0000-4000-8000-000000000002');
select throws_ok(
  $$select public.rpc_rider_pickup_problem('c2750000-0000-4000-8000-0000000000f1', 'Shop closed', 'The shop is closed and dark.')$$,
  'P0002', 'This order is not assigned to you.', 'another rider cannot cancel it');

select pg_temp.as_user('c2750000-0000-4000-8000-000000000001');
select is(pg_temp.hint_of($$select public.rpc_rider_pickup_problem('c2750000-0000-4000-8000-0000000000f1', '  ', 'The shop is closed and dark.')$$),
  'reason_required', 'a reason is needed');
select is(pg_temp.hint_of($$select public.rpc_rider_pickup_problem('c2750000-0000-4000-8000-0000000000f1', 'Shop closed', 'closed')$$),
  'details_required', 'and a little detail');
select is(pg_temp.hint_of($$select public.rpc_rider_pickup_problem('c2750000-0000-4000-8000-0000000000f1', 'Shop closed',
    'The shop is closed and dark.', array['c2750000-0000-4000-8000-000000000031/c2750000-0000-4000-8000-0000000000f1/never.jpg'])$$),
  'photo_not_found', 'a photo must really be uploaded');

-- ═══════════════════════════════════════════════ the report cancels the order

select is((public.rpc_rider_pickup_problem('c2750000-0000-4000-8000-0000000000f1', 'Shop closed',
    'The shop is closed and dark.', array['c2750000-0000-4000-8000-000000000031/c2750000-0000-4000-8000-0000000000f1/issue-a.jpg'])
    ->> 'message'),
  'Order cancelled. Live operations have your report and will refund the customer. You are free for the next delivery.',
  'the rider is told it is cancelled and the customer will be refunded');
select is((select count(*)::int from jsonb_array_elements(public.rpc_my_rider_jobs() -> 'jobs') j
            where j ->> 'orderId' = 'c2750000-0000-4000-8000-0000000000f1'),
  0, 'the job is no longer the rider''s');
select ok((public.rpc_rider_pickup_problem('c2750000-0000-4000-8000-0000000000f1', 'Shop closed',
    'The shop is closed and dark.') ->> 'already')::boolean,
  'sending it again changes nothing');

reset role;
select is((select stage::text || '|' || cancel_reason_code || '|' || cancel_note from public.order
            where id = 'c2750000-0000-4000-8000-0000000000f1'),
  'cancelled|rider_pickup_problem|Shop closed', 'the order is cancelled with the rider''s reason');
select is((select state::text || '|' || end_reason from dispatch.job
            where order_id = 'c2750000-0000-4000-8000-0000000000f1'),
  'cancelled|rider_pickup_problem', 'and its dispatch job');
select is((select presence::text from public.rider where id = 'c2750000-0000-4000-8000-000000000031'),
  'online', 'the rider is back online for the next delivery');
select is((select count(*)::int from public.order_event
            where order_id = 'c2750000-0000-4000-8000-0000000000f1' and kind = 'cancelled' and actor_type = 'rider'),
  1, 'the order says it was cancelled at the pickup, once');
select ok((select severity::text = 'major'
                  and rider_id = 'c2750000-0000-4000-8000-000000000031'
                  and description like '%Shop closed%The shop is closed and dark.%'
                  and description like '%Photos: c2750000-0000-4000-8000-000000000031/%issue-a.jpg%'
                  and description like '%The customer paid KES 625. Refund it from the order.%'
             from public.incident where order_reference = 'PICKUP-275-A'),
  'live operations get the report, the photo and the refund owed');
select is((select count(*)::int from audit.audit_event
            where action = 'order.rider_pickup_problem'
              and target_id = 'c2750000-0000-4000-8000-0000000000f1'),
  1, 'it is audited once');

-- ═══════════════════════════════════════════════ collected, unpaid, test-paid

set local role authenticated;
select pg_temp.as_user('c2750000-0000-4000-8000-000000000003');
select is(pg_temp.hint_of($$select public.rpc_rider_pickup_problem('c2750000-0000-4000-8000-0000000000f2', 'Shop closed', 'The shop is closed and dark.')$$),
  'picked_up', 'after pickup it points to "Can''t deliver it?"');
select is((public.rpc_rider_pickup_problem('c2750000-0000-4000-8000-0000000000f3', 'Not ready',
    'Waited 40 minutes and it is still not ready.') ->> 'message'),
  'Order cancelled. Live operations have your report. You are free for the next delivery.',
  'an unpaid order promises no refund');
select lives_ok($$select public.rpc_rider_pickup_problem('c2750000-0000-4000-8000-0000000000f4', 'Items unsuitable',
    'The parcel is leaking and unsafe to carry.')$$, 'a test-paid order is cancelled too');

reset role;
select is((select state::text from public.payment where order_id = 'c2750000-0000-4000-8000-0000000000f3'),
  'abandoned', 'the unpaid payment is abandoned, as when the customer cancels');
select ok((select bool_and(case order_reference
                    when 'PICKUP-275-C' then description like '%The customer had not paid.%'
                    when 'PICKUP-275-D' then description like '%Test-paid order: nothing to refund.%' end)
             from public.incident where order_reference in ('PICKUP-275-C', 'PICKUP-275-D')),
  'the incident says when nothing is owed');

select * from finish();
rollback;
