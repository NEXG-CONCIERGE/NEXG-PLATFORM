-- The review rider (20270364000100): while online it is offered demo
-- deliveries at a review shop and walks them with the real rider steps; a
-- decline or timeout ends the demo without escalating; real riders never see
-- it and it never sees real orders; its pay for a demo is test pay.

begin;
create extension if not exists pgtap with schema extensions;
select plan(22);

create temp table t (k text primary key, v text);
insert into t values ('nbo', (select id::text from public.city where slug = 'nairobi'));

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, is_anonymous, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', 'c2680000-0000-4000-8000-000000000001',
   'authenticated', 'authenticated', 'reviewrider268@example.test', now(), false, now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'c2680000-0000-4000-8000-000000000002',
   'authenticated', 'authenticated', 'rider268@example.test', now(), false, now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'c2680000-0000-4000-8000-000000000003',
   'authenticated', 'authenticated', 'second268@example.test', now(), false, now(), now());

-- A rate card, so a finished trip writes pay.
update public.rider_rate_card set status = 'archived'
 where city_id = (select v::uuid from t where k = 'nbo') and status = 'current';
insert into public.rider_rate_card (city_id, version, effective_from, status,
  base_per_trip_kes, per_km_after_2km_kes, paid_waiting_per_5min_kes, cancellation_after_pickup_kes)
values ((select v::uuid from t where k = 'nbo'), '[v268]', now() - interval '1 day', 'current',
        150, 20, 10, 100);

-- Only this test's review shop, so the demo is made there.
update public.merchant set accepts_test_payments = false where accepts_test_payments;
insert into public.merchant (id, legal_name, trading_name, category, contact_name,
                             contact_phone, contact_email, city_id, status, explore_visible,
                             accepting_orders, went_live_at, accepts_test_payments)
values ('c2680000-0000-4000-8000-00000000000a', '[Legal 268] Ltd', '[Review Grill 268]', 'restaurant',
        '[Contact]', '+254700026810', 'shop268@example.test',
        (select v::uuid from t where k = 'nbo'), 'live', true, true, now() - interval '30 days', true);
insert into public.merchant_branch (id, merchant_id, name, address_text, is_primary, latitude, longitude)
values ('c2680000-0000-4000-8000-0000000000ba', 'c2680000-0000-4000-8000-00000000000a',
        '[Main]', '[Westlands]', true, -1.2676, 36.8108);

insert into public.rider (id, user_id, first_name, last_name, phone, city_id, vehicle, plate_no,
                          status, presence, activated_at, is_review, last_location, last_location_at, last_seen_at)
values
  ('c2680000-0000-4000-8000-000000000031', 'c2680000-0000-4000-8000-000000000001',
   'NexG', 'Rider', '+254700026821', (select v::uuid from t where k = 'nbo'),
   'motorbike', '[PLATE268R]', 'active', 'offline', now(), true, null, null, null),
  ('c2680000-0000-4000-8000-000000000032', 'c2680000-0000-4000-8000-000000000002',
   '[Rider]', '[268]', '+254700026822', (select v::uuid from t where k = 'nbo'),
   'motorbike', '[PLATE268]', 'active', 'online', now(), false,
   extensions.st_setsrid(extensions.st_makepoint(36.8110, -1.2677), 4326)::extensions.geography, now(), now());

create function pg_temp.as_rider() returns void language sql as $$
  select set_config('request.jwt.claims', jsonb_build_object(
    'sub', 'c2680000-0000-4000-8000-000000000001', 'role', 'authenticated', 'is_anonymous', false)::text, true)
$$;
/* The review rider's latest demo. */
create function pg_temp.demo() returns uuid language sql as $$
  select order_id from dispatch.review_demo order by created_at desc, order_id limit 1
$$;
create function pg_temp.offer() returns uuid language sql as $$
  select o.id from dispatch.offer o join dispatch.job j on j.id = o.job_id
   where j.order_id = pg_temp.demo() order by o.offered_at desc limit 1
$$;
/* Lets the next demo be made at once (the 30-second pause has passed). */
create function pg_temp.later() returns void language sql as $$
  update dispatch.review_demo set created_at = created_at - interval '1 minute'
$$;

select is(
  (select count(*)::int from dispatch.fn_riders_now((select v::uuid from t where k = 'nbo'))
    where rider_id = 'c2680000-0000-4000-8000-000000000031'), 0,
  'the rider search never sees the review rider');
select throws_ok(
  $$insert into public.rider (user_id, first_name, last_name, phone, city_id, vehicle, plate_no, status, activated_at, is_review)
    values ('c2680000-0000-4000-8000-000000000003', '[Second]', '[Review]', '+254700026823',
            (select v::uuid from t where k = 'nbo'), 'motorbike', '[P2]', 'active', now(), true)$$,
  '23505', null, 'one review rider per city');

select is((public.cron_review_rider_demo() ->> 'offered')::int, 0, 'offline: no demo');

update public.rider set presence = 'online' where id = 'c2680000-0000-4000-8000-000000000031';
-- Going online offers the demo at once (20270379000100); the timer has nothing left to do.
select is((select count(*)::int from dispatch.review_demo where rider_id = 'c2680000-0000-4000-8000-000000000031'),
  1, 'online: a demo delivery is offered');
select is((select concat_ws('|', o.stage, o.merchant_id, p.is_test, p.state)
             from public.order o join public.payment p on p.order_id = o.id where o.id = pg_temp.demo()),
  'ready|c2680000-0000-4000-8000-00000000000a|t|paid',
  'ready to collect at the review shop, paid with test keys');
select is((select count(*)::int from dispatch.offer
            where rider_id = 'c2680000-0000-4000-8000-000000000032'), 0,
  'no real rider is offered it');
select is((public.cron_review_rider_demo() ->> 'offered')::int, 0, 'one demo on offer at a time');

select set_config('t.offer', coalesce(pg_temp.offer()::text, ''), true), set_config('t.demo', coalesce(pg_temp.demo()::text, ''), true);
set local role authenticated;
select pg_temp.as_rider();
select is(jsonb_array_length(coalesce(public.rpc_my_rider_offers() -> 'offers', public.rpc_my_rider_offers())), 1,
  'the Rider app lists the offer');

-- Declined: the demo ends at once, and nothing is escalated.
select dispatch.rpc_offer_respond(current_setting('t.offer')::uuid, false, 'other');
reset role;
select set_config('request.jwt.claims', '', true);
select is((select stage::text from public.order where id = pg_temp.demo()), 'cancelled',
  'declined: the demo order is cancelled');
select is((select state::text from dispatch.job where order_id = pg_temp.demo()), 'cancelled',
  'and its job, not escalated');

-- The next one, accepted and walked through.
select pg_temp.later();
select is((public.cron_review_rider_demo() ->> 'offered')::int, 1, 'a new demo after the pause');

select set_config('t.offer', coalesce(pg_temp.offer()::text, ''), true), set_config('t.demo', coalesce(pg_temp.demo()::text, ''), true);
set local role authenticated;
select pg_temp.as_rider();
select is((dispatch.rpc_offer_respond(current_setting('t.offer')::uuid, true) ->> 'accepted')::boolean, true,
  'the reviewer accepts it');
reset role;
select set_config('request.jwt.claims', '', true);

-- This demo's situation may have the shop still preparing (20270364000200): play the shop.
update public.order set stage = 'ready', ready_at = now() where id = pg_temp.demo() and stage = 'preparing';

-- The review shop timer leaves it alone, however long it waits.
update public.order_event set at = at - interval '10 minutes' where order_id = pg_temp.demo();
update public.order set placed_at = placed_at - interval '10 minutes' where id = pg_temp.demo();
select public.cron_review_shop_orders();
select is((select stage::text from public.order where id = pg_temp.demo()), 'ready',
  'the review shop timer does not take the reviewer''s steps');

insert into storage.objects (bucket_id, name, owner)
values ('rider-proof', 'c2680000-0000-4000-8000-000000000031/' || pg_temp.demo() || '/door.jpg',
        'c2680000-0000-4000-8000-000000000001');

select set_config('t.offer', coalesce(pg_temp.offer()::text, ''), true), set_config('t.demo', coalesce(pg_temp.demo()::text, ''), true);
set local role authenticated;
select pg_temp.as_rider();
select public.rpc_rider_order_step(current_setting('t.demo')::uuid, 'at_pickup');
select is(public.rpc_rider_order_step(current_setting('t.demo')::uuid, 'picked_up') ->> 'stage', 'picked_up', 'picked up');
select is(public.rpc_rider_order_step(current_setting('t.demo')::uuid, 'arriving') ->> 'stage', 'arriving', 'arriving');
select is(public.rpc_rider_order_step(current_setting('t.demo')::uuid, 'delivered', 'guest', null,
            'c2680000-0000-4000-8000-000000000031/' || current_setting('t.demo')::uuid || '/door.jpg') ->> 'stage',
  'delivered', 'delivered with a photo (the demo customer has no code)');
reset role;
select set_config('request.jwt.claims', '', true);

select is((select state::text from dispatch.job where order_id = pg_temp.demo()), 'completed',
  'the job is completed');
select is((select is_test from public.rider_earning
            where order_reference = (select reference from public.order where id = pg_temp.demo())), true,
  'the review rider''s pay for a demo is test pay');

-- Timed out: ended by the dispatch tick, not escalated.
select pg_temp.later();
select public.cron_review_rider_demo();
update dispatch.offer set expires_at = now() - interval '1 second' where id = pg_temp.offer();
select dispatch.cron_advance();
select is((select state::text from dispatch.job where order_id = pg_temp.demo()), 'cancelled',
  'timed out: the demo ends instead of escalating');

-- Left for 45 minutes after it was accepted: ended.
select pg_temp.later();
select public.cron_review_rider_demo();
select set_config('t.offer', coalesce(pg_temp.offer()::text, ''), true), set_config('t.demo', coalesce(pg_temp.demo()::text, ''), true);
set local role authenticated;
select pg_temp.as_rider();
select dispatch.rpc_offer_respond(current_setting('t.offer')::uuid, true);
reset role;
select set_config('request.jwt.claims', '', true);
update dispatch.review_demo set created_at = now() - interval '50 minutes' where order_id = pg_temp.demo();
select is((public.cron_review_rider_demo() ->> 'ended')::int, 1, 'an abandoned demo is ended');
select is((select presence::text from public.rider where id = 'c2680000-0000-4000-8000-000000000031'), 'online',
  'and the review rider is free again');

-- A real order at a real shop is never offered to the review rider.
select is((select count(*)::int from dispatch.offer o
            where o.rider_id = 'c2680000-0000-4000-8000-000000000031'
              and not exists (select 1 from dispatch.job j join dispatch.review_demo d on d.order_id = j.order_id
                               where j.id = o.job_id)), 0,
  'every offer the review rider got was a demo');

select * from finish();
rollback;
