-- Riders are paid on the road distance (20270361000100): a job starts on the
-- straight line x 1.3, the road from Google replaces it once, only the
-- service role can set it, and the trip pays from it.

begin;
create extension if not exists pgtap with schema extensions;
select plan(12);

create temp table t (k text primary key, v text);
insert into t values ('nbo', (select id::text from public.city where slug = 'nairobi'));

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, is_anonymous, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', 'c2700000-0000-4000-8000-000000000001',
   'authenticated', 'authenticated', 'rider270@example.test', now(), false, now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'c2700000-0000-4000-8000-000000000002',
   'authenticated', 'authenticated', 'other270@example.test', now(), false, now(), now());

-- Nairobi's card as the owner set it: 180 a trip for the first 2 km, 90 a km after.
update public.rider_rate_card set status = 'archived'
 where city_id = (select v::uuid from t where k = 'nbo') and status = 'current';
insert into public.rider_rate_card (city_id, version, effective_from, status,
  base_per_trip_kes, per_km_after_2km_kes, paid_waiting_per_5min_kes, cancellation_after_pickup_kes)
values ((select v::uuid from t where k = 'nbo'), '[v270]', now() - interval '1 day', 'current', 180, 90, 20, 100);

insert into public.merchant (id, legal_name, trading_name, category, contact_name,
                             contact_phone, contact_email, city_id, status, explore_visible,
                             accepting_orders, went_live_at)
values ('c2700000-0000-4000-8000-00000000000a', '[Legal 270] Ltd', '[Shop 270]', 'restaurant',
        '[Contact]', '+254700027010', 'shop270@example.test',
        (select v::uuid from t where k = 'nbo'), 'live', true, true, now() - interval '30 days');
insert into public.merchant_branch (id, merchant_id, name, is_primary, latitude, longitude)
values ('c2700000-0000-4000-8000-0000000000ba', 'c2700000-0000-4000-8000-00000000000a', '[Main]', true,
        -1.2676, 36.8108);
insert into public.rider (id, user_id, first_name, last_name, phone, city_id, vehicle, plate_no,
                          status, presence, activated_at)
values
  ('c2700000-0000-4000-8000-000000000031', 'c2700000-0000-4000-8000-000000000001',
   '[Rider]', '[270]', '+254700027021', (select v::uuid from t where k = 'nbo'),
   'motorbike', '[PLATE270]', 'active', 'online', now()),
  ('c2700000-0000-4000-8000-000000000032', 'c2700000-0000-4000-8000-000000000002',
   '[Other]', '[270]', '+254700027022', (select v::uuid from t where k = 'nbo'),
   'motorbike', '[PLATE270B]', 'active', 'online', now());

insert into public.order (id, reference, merchant_id, branch_id, city_id, channel, dropoff_label, dropoff_point,
  stage, payment_method, payment_status, subtotal_cents, delivery_fee_cents, total_cents, currency, rider_id)
values ('c2709000-0000-4000-8000-0000000000a1', 'ROAD-270', 'c2700000-0000-4000-8000-00000000000a',
        'c2700000-0000-4000-8000-0000000000ba', (select v::uuid from t where k = 'nbo'), 'web', '[Customer]',
        extensions.st_setsrid(extensions.st_makepoint(36.8188, -1.2586), 4326)::extensions.geography,
        'ready', 'mpesa_stk', 'paid', 50000, 10000, 60000, 'KES', 'c2700000-0000-4000-8000-000000000031');
insert into dispatch.job (id, order_id, city_id, pickup_point, dropoff_point, pickup_label, dropoff_label,
                          distance_km, state, assigned_rider_id, assigned_at)
values ('c2709000-0000-4000-8000-0000000000b1', 'c2709000-0000-4000-8000-0000000000a1',
        (select v::uuid from t where k = 'nbo'),
        extensions.st_setsrid(extensions.st_makepoint(36.8108, -1.2676), 4326)::extensions.geography,
        extensions.st_setsrid(extensions.st_makepoint(36.8188, -1.2586), 4326)::extensions.geography,
        '[Shop 270]', '[Customer]', 2.00, 'assigned', 'c2700000-0000-4000-8000-000000000031', now());

-- 1. The estimate
select is((select concat_ws('|', straight_km, distance_km, route_source) from dispatch.job
            where id = 'c2709000-0000-4000-8000-0000000000b1'),
  '2.00|2.60|straight_line', 'a new job starts on the straight line x 1.3');

-- 2. The rider reads their pins; nobody else can
create function pg_temp.as_user(p text) returns void language sql as $$
  select set_config('request.jwt.claims', jsonb_build_object(
    'sub', p, 'role', 'authenticated', 'is_anonymous', false)::text, true)
$$;
set local role authenticated;
select pg_temp.as_user('c2700000-0000-4000-8000-000000000001');
select is((public.rpc_my_job_route('c2709000-0000-4000-8000-0000000000b1') -> 'pickup' ->> 'latitude')::numeric,
  -1.2676, 'the assigned rider reads the shop''s pin');
select is(public.rpc_my_job_route('c2709000-0000-4000-8000-0000000000b1') -> 'route', 'null'::jsonb,
  'no route stored yet');
select throws_ok($$select public.rpc_job_route_set('c2709000-0000-4000-8000-0000000000b1', 99000, 600, '[]'::jsonb)$$,
  '42501', null, 'a rider cannot set what they are paid on');
select pg_temp.as_user('c2700000-0000-4000-8000-000000000002');
select throws_ok($$select public.rpc_my_job_route('c2709000-0000-4000-8000-0000000000b1')$$,
  'P0002', null, 'another rider cannot read it');
reset role;
select set_config('request.jwt.claims', '', true);

select ok(has_function_privilege('service_role', 'public.rpc_job_route_set(uuid, integer, integer, jsonb)', 'execute'),
  'the job-route function (service role) can store it');

-- 3. Google's road replaces the estimate, once
select is((public.rpc_job_route_set('c2709000-0000-4000-8000-0000000000b1', 4120, 780,
            '[{"latitude": -1.2676, "longitude": 36.8108}, {"latitude": -1.2586, "longitude": 36.8188}]'::jsonb)
          ->> 'distanceKm')::numeric, 4.12, 'the road is stored');
select is((select concat_ws('|', straight_km, distance_km, route_km, route_source) from dispatch.job
            where id = 'c2709000-0000-4000-8000-0000000000b1'),
  '2.00|4.12|4.12|google', 'and the trip is now the road distance');
select is(public.rpc_job_route_set('c2709000-0000-4000-8000-0000000000b1', 9000, 900, '[]'::jsonb) ->> 'already',
  'true', 'a second route does not replace the first');
select throws_ok($$select public.rpc_job_route_set('c2709000-0000-4000-8000-0000000000b1', 0, 10, '[]'::jsonb)$$,
  '22023', null, 'a nonsense route is refused');

-- 4. The pay
select is((public.fn_rider_trip_pay((select v::uuid from t where k = 'nbo'), 4.12, 0) ->> 'totalKes')::int, 450,
  '4.12 km by road pays 180 for the first 2 km + 3 started km x 90');

set local role authenticated;
select pg_temp.as_user('c2700000-0000-4000-8000-000000000001');
select is(((public.rpc_my_rider_jobs() -> 'jobs' -> 0) ->> 'tripKm')::numeric, 4.12,
  'the rider sees the road distance');
reset role;

select * from finish();
rollback;
