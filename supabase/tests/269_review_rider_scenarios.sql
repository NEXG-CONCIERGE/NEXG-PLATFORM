-- Every rider workflow for the store reviewers (20270357000200): demos near
-- the reviewer, five situations in turn, demo pay and payout, tickets marked,
-- no phone change, and the applicant reset.

begin;
create extension if not exists pgtap with schema extensions;
select plan(33);

create temp table t (k text primary key, v text);
insert into t values ('nbo', (select id::text from public.city where slug = 'nairobi'));

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, is_anonymous, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', 'c2690000-0000-4000-8000-000000000001',
   'authenticated', 'authenticated', 'reviewrider269@example.test', now(), false, now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'c2690000-0000-4000-8000-000000000002',
   'authenticated', 'authenticated', 'applicant269@example.test', now(), false, now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'c2690000-0000-4000-8000-000000000003',
   'authenticated', 'authenticated', 'second269@example.test', now(), false, now(), now());

update public.rider_rate_card set status = 'archived'
 where city_id = (select v::uuid from t where k = 'nbo') and status = 'current';
insert into public.rider_rate_card (city_id, version, effective_from, status,
  base_per_trip_kes, per_km_after_2km_kes, paid_waiting_per_5min_kes, cancellation_after_pickup_kes)
values ((select v::uuid from t where k = 'nbo'), '[v269]', now() - interval '1 day', 'current',
        150, 20, 10, 100);

-- The demo shop, as scripts/review-rider.sh makes it: hidden from Explore, a test tenant.
update public.merchant set accepts_test_payments = false where accepts_test_payments;
insert into public.merchant (id, legal_name, trading_name, category, contact_name,
                             contact_phone, contact_email, city_id, status, explore_visible,
                             accepting_orders, went_live_at, accepts_test_payments)
values ('a7a7a7a7-1111-4000-8000-000000000001', 'NexG Demo Kitchen', 'NexG Demo Kitchen', 'restaurant',
        '[Contact]', '+254700026910', 'demo269@example.test',
        (select v::uuid from t where k = 'nbo'), 'live', false, true, now(), true);
insert into public.merchant_branch (id, merchant_id, name, address_text, is_primary, latitude, longitude)
values ('a7a7a7a7-2222-4000-8000-000000000001', 'a7a7a7a7-1111-4000-8000-000000000001',
        'Demo kitchen', 'Demo address', true, -1.2676, 36.8108);

-- The review rider, online in San Francisco; the applicant, submitted two hours ago.
insert into public.rider (id, user_id, first_name, last_name, phone, city_id, vehicle, plate_no,
                          status, presence, activated_at, is_review, last_location, last_location_at, last_seen_at)
values ('c2690000-0000-4000-8000-000000000031', 'c2690000-0000-4000-8000-000000000001',
        'NexG', 'Rider', '+254700026921', (select v::uuid from t where k = 'nbo'),
        'motorbike', '[PLATE269R]', 'active', 'online', now(), true,
        extensions.st_setsrid(extensions.st_makepoint(-122.4194, 37.7749), 4326)::extensions.geography,
        now(), now());
insert into public.rider (id, user_id, first_name, last_name, phone, city_id, vehicle, plate_no,
                          status, is_review, submitted_at)
values ('c2690000-0000-4000-8000-000000000032', 'c2690000-0000-4000-8000-000000000002',
        'NexG', 'Applicant', '+254700026922', (select v::uuid from t where k = 'nbo'),
        'motorbike', '[PLATE269A]', 'under_review', true, now() - interval '2 hours');

-- The applicant uploaded a document two hours ago; the review rider's is verified.
insert into public.document (owner_type, owner_id, requirement_id, storage_path, mime, size_bytes,
                             status, reviewed_at, created_at)
select 'rider', o.id, q.id, 'rider/269/' || o.id || '.jpg', 'image/jpeg', 1, o.st,
       case when o.st = 'verified' then now() end, now() - interval '2 hours'
  from (values ('c2690000-0000-4000-8000-000000000032'::uuid, 'uploaded'::public.document_status),
               ('c2690000-0000-4000-8000-000000000031'::uuid, 'verified'::public.document_status)) o(id, st)
  cross join public.document_requirement q
 where q.owner_type = 'rider' and q.kind = 'good_conduct';

select throws_ok(
  $$insert into public.rider (user_id, first_name, last_name, phone, city_id, vehicle, plate_no,
                              status, activated_at, is_review)
    values ('c2690000-0000-4000-8000-000000000003', '[Second]', '[Review]', '+254700026923',
            (select v::uuid from t where k = 'nbo'), 'motorbike', '[P2]', 'active', now(), true)$$,
  '23505', null, 'one active review rider per city (the applicant does not count)');

create function pg_temp.as_rider() returns void language sql as $$
  select set_config('request.jwt.claims', jsonb_build_object(
    'sub', 'c2690000-0000-4000-8000-000000000001', 'role', 'authenticated', 'is_anonymous', false)::text, true)
$$;
create function pg_temp.demo() returns uuid language sql as $$
  select order_id from dispatch.review_demo order by created_at desc, order_id limit 1
$$;
create function pg_temp.keep() returns void language sql as $$
  select set_config('t.demo', pg_temp.demo()::text, true),
         set_config('t.offer', (select o.id::text from dispatch.offer o join dispatch.job j on j.id = o.job_id
                                 where j.order_id = pg_temp.demo() order by o.offered_at desc limit 1), true)
$$;
create function pg_temp.later() returns void language sql as $$
  update dispatch.review_demo set created_at = created_at - interval '1 minute'
$$;
create function pg_temp.photo() returns text language sql as $$
  insert into storage.objects (bucket_id, name, owner)
  values ('rider-proof', 'c2690000-0000-4000-8000-000000000031/' || current_setting('t.demo') || '/p.jpg',
          'c2690000-0000-4000-8000-000000000001')
  on conflict do nothing
  returning name
$$;
create function pg_temp.stage() returns text language sql as $$
  select stage::text from public.order where id = current_setting('t.demo')::uuid
$$;
create function pg_temp.system() returns void language sql as $$
  select set_config('request.jwt.claims', '', true)
$$;

-- ══════════════════════════════════════ 1. the code at the door, near the reviewer

select is((public.cron_review_rider_demo() ->> 'offered')::int, 1, 'a demo is offered');
select pg_temp.keep();
select is((select scenario from dispatch.review_demo where order_id = pg_temp.demo()), 'code',
  'the first situation is the code at the door');
select ok((select abs(latitude - 37.7789) < 0.001 and abs(longitude - (-122.4154)) < 0.001
             from public.merchant_branch where id = 'a7a7a7a7-2222-4000-8000-000000000001'),
  'the demo shop is moved about 600 m from the reviewer');
select ok((select o.distance_km < 2 from dispatch.offer o where o.id = current_setting('t.offer')::uuid),
  'and the offer says it is close');
select ok((select dropoff_note like '%' || h.code || '%' from public.order o
             join public.order_handoff_code h on h.order_id = o.id where o.id = pg_temp.demo()),
  'the card prints the customer''s code');
select set_config('t.code', (select code from public.order_handoff_code where order_id = pg_temp.demo()), true);

set local role authenticated;
select pg_temp.as_rider();
select dispatch.rpc_offer_respond(current_setting('t.offer')::uuid, true);
select public.rpc_rider_order_step(current_setting('t.demo')::uuid, 'at_pickup');
select public.rpc_rider_order_step(current_setting('t.demo')::uuid, 'picked_up');
select public.rpc_rider_order_step(current_setting('t.demo')::uuid, 'arriving');
select is(public.rpc_rider_verify_handoff_code(current_setting('t.demo')::uuid, current_setting('t.code')) ->> 'verified',
  'true', 'the code checks out');
select is(public.rpc_rider_order_step(current_setting('t.demo')::uuid, 'delivered', 'guest') ->> 'stage',
  'delivered', 'delivered with the code');
reset role;
select pg_temp.system();

-- ══════════════════════════════════════ 2. the shop is not ready

select pg_temp.later();
select public.cron_review_rider_demo();
select pg_temp.keep();
select is(pg_temp.stage(), 'preparing', 'situation 2: the shop is still preparing');
set local role authenticated;
select pg_temp.as_rider();
select dispatch.rpc_offer_respond(current_setting('t.offer')::uuid, true);
select public.rpc_rider_order_step(current_setting('t.demo')::uuid, 'at_pickup');
select throws_ok($$select public.rpc_rider_order_step(current_setting('t.demo')::uuid, 'picked_up')$$,
  '22023', null, 'it cannot be collected yet');
select is(public.rpc_rider_order_step(current_setting('t.demo')::uuid, 'waiting') ->> 'ok', 'true',
  'the rider reports the wait');
reset role;
select pg_temp.system();
select public.cron_review_rider_demo();
select is(pg_temp.stage(), 'preparing', 'still preparing straight after arriving');
update dispatch.job set at_pickup_at = at_pickup_at - interval '3 minutes'
 where order_id = current_setting('t.demo')::uuid;
select public.cron_review_rider_demo();
select is(pg_temp.stage(), 'ready', 'ready two minutes after the rider arrived');
select pg_temp.photo();
set local role authenticated;
select pg_temp.as_rider();
select public.rpc_rider_order_step(current_setting('t.demo')::uuid, 'picked_up');
select is(public.rpc_rider_order_step(current_setting('t.demo')::uuid, 'delivered', 'askari', null,
            'c2690000-0000-4000-8000-000000000031/' || current_setting('t.demo') || '/p.jpg') ->> 'stage',
  'delivered', 'then delivered');
reset role;
select pg_temp.system();

-- ══════════════════════════════════════ 3. the shop enters the pickup code

select pg_temp.later();
select public.cron_review_rider_demo();
select pg_temp.keep();
select is((select scenario from dispatch.review_demo where order_id = pg_temp.demo()), 'pickup_code',
  'situation 3: the pickup code');
set local role authenticated;
select pg_temp.as_rider();
select dispatch.rpc_offer_respond(current_setting('t.offer')::uuid, true);
select ok(public.rpc_my_rider_pickup_code(current_setting('t.demo')::uuid) ->> 'code' ~ '^[0-9]{4}$',
  'the rider sees their pickup code');
select public.rpc_rider_order_step(current_setting('t.demo')::uuid, 'at_pickup');
reset role;
select pg_temp.system();
update dispatch.job set at_pickup_at = at_pickup_at - interval '1 minute'
 where order_id = current_setting('t.demo')::uuid;
select public.cron_review_rider_demo();
select is(pg_temp.stage(), 'picked_up', 'the shop enters it and hands the order over');
select pg_temp.photo();
set local role authenticated;
select pg_temp.as_rider();
select is(public.rpc_rider_order_step(current_setting('t.demo')::uuid, 'delivered', 'reception', null,
            'c2690000-0000-4000-8000-000000000031/' || current_setting('t.demo') || '/p.jpg') ->> 'stage',
  'delivered', 'then delivered');
reset role;
select pg_temp.system();

-- ══════════════════════════════════════ 4. photo (walked in 268); declined here

select pg_temp.later();
select public.cron_review_rider_demo();
select pg_temp.keep();
select is((select scenario from dispatch.review_demo where order_id = pg_temp.demo()), 'photo',
  'situation 4: left with the askari');
set local role authenticated;
select pg_temp.as_rider();
select dispatch.rpc_offer_respond(current_setting('t.offer')::uuid, false, 'other');
reset role;
select pg_temp.system();

-- ══════════════════════════════════════ 5. it can't be delivered

select pg_temp.later();
select public.cron_review_rider_demo();
select pg_temp.keep();
select is((select scenario from dispatch.review_demo where order_id = pg_temp.demo()), 'cant_deliver',
  'situation 5: the customer does not answer');
select pg_temp.photo();
set local role authenticated;
select pg_temp.as_rider();
select dispatch.rpc_offer_respond(current_setting('t.offer')::uuid, true);
select public.rpc_rider_order_step(current_setting('t.demo')::uuid, 'at_pickup');
select public.rpc_rider_order_step(current_setting('t.demo')::uuid, 'picked_up');
select is(public.rpc_rider_disposal_request(current_setting('t.demo')::uuid, 'Customer not answering',
            'c2690000-0000-4000-8000-000000000031/' || current_setting('t.demo') || '/p.jpg') ->> 'status',
  'pending', 'the rider asks to dispose of it');
reset role;
select pg_temp.system();
update public.order_disposal set requested_at = requested_at - interval '1 minute'
 where order_id = current_setting('t.demo')::uuid;
select public.cron_review_rider_demo();
select is((select concat_ws('|', o.stage, o.cancel_reason_code, d.status)
             from public.order o join public.order_disposal d on d.order_id = o.id
            where o.id = current_setting('t.demo')::uuid),
  'cancelled|disposed_undeliverable|approved', 'and it is approved, as live operations would');
select is((select presence::text from public.rider where id = 'c2690000-0000-4000-8000-000000000031'), 'online',
  'the review rider is free again');

-- ══════════════════════════════════════ the account

select is((select count(*)::int from public.rider_earning
            where rider_id = 'c2690000-0000-4000-8000-000000000031' and not is_test), 0,
  'none of the demo pay is real pay');

set local role authenticated;
select pg_temp.as_rider();
select ok((public.rpc_rider_payout_overview() ->> 'availableKes')::int > 0,
  'Earnings show the demo pay');
select is(public.rpc_rider_payout_request(100) ->> 'demo', 'true',
  'an early payout gets a demo answer');
reset role;
select pg_temp.system();
select is((select count(*)::int from public.rider_payout_request
            where rider_id = 'c2690000-0000-4000-8000-000000000031'), 0,
  'and nothing is sent to Finance');

select throws_ok(
  $$insert into public.rider_phone_change (rider_id, kind, new_phone, code_hash, expires_at)
    values ('c2690000-0000-4000-8000-000000000031', 'account', '+254700099999', 'x', now() + interval '10 minutes')$$,
  '23514', null, 'the review account cannot change its phone number');

insert into public.support_ticket (reference, channel, from_role, topic, full_name, email, body, user_id)
values ('NX-T-26901', 'web_form', 'guest', 'something_else', 'NexG Rider', 'reviewrider269@example.test',
        'Testing support', 'c2690000-0000-4000-8000-000000000001');
select is((select full_name from public.support_ticket where reference = 'NX-T-26901'),
  '[App review] NexG Rider', 'a ticket from a review account is marked');

select is((select status::text from public.rider where id = 'c2690000-0000-4000-8000-000000000032'), 'applied',
  'the applicant goes back to the start after 30 minutes');

select is((select count(*)::int from public.document
            where owner_id = 'c2690000-0000-4000-8000-000000000032' and superseded_at is null), 0,
  'its uploads are set aside, so the next reviewer uploads afresh');

select is((select count(*)::int from public.document
            where owner_id = 'c2690000-0000-4000-8000-000000000031' and superseded_at is null
              and status = 'verified'), 1,
  'the active review rider keeps its verified documents');

select is((select count(*)::int from dispatch.fn_riders_now((select v::uuid from t where k = 'nbo'))
            where rider_id in ('c2690000-0000-4000-8000-000000000031', 'c2690000-0000-4000-8000-000000000032')), 0,
  'neither review account is ever in the rider search');

select * from finish();
rollback;
