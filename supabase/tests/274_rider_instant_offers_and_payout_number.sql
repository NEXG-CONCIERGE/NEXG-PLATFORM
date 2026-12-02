-- An approved rider's M-Pesa number starts as their own phone, and a review
-- rider going online is offered a demo at once (20270379000100).

begin;
create extension if not exists pgtap with schema extensions;
select plan(11);

create temp table t (k text primary key, v text);
insert into t values ('nbo', (select id::text from public.city where slug = 'nairobi'));

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, is_anonymous, created_at, updated_at)
select '00000000-0000-0000-0000-000000000000', ('c2720000-0000-4000-8000-00000000000' || n)::uuid,
       'authenticated', 'authenticated', 'rider272-' || n || '@example.test', now(), false, now(), now()
  from generate_series(1, 6) n;

-- ═══════════════════════════════════════════════ the M-Pesa number

-- Applying: no number yet, as 20260101004600 wants.
insert into public.rider (id, user_id, first_name, last_name, phone, phone_verified_at, city_id,
                          vehicle, plate_no, status)
values ('c2720000-0000-4000-8000-000000000011', 'c2720000-0000-4000-8000-000000000001',
        '[First]', '[Rider]', '+254712272011', now(), (select v::uuid from t where k = 'nbo'),
        'motorbike', '[P272A]', 'applied');
select is((select payout_msisdn from public.rider where id = 'c2720000-0000-4000-8000-000000000011'),
  null, 'an applicant''s payout step is not filled in for them');

update public.rider set status = 'active', activated_at = now()
 where id = 'c2720000-0000-4000-8000-000000000011';
select is((select payout_msisdn from public.rider where id = 'c2720000-0000-4000-8000-000000000011'),
  '+254712272011', 'approved, their own phone is their M-Pesa number');
select is((select payout_msisdn_changed_at from public.rider where id = 'c2720000-0000-4000-8000-000000000011'),
  null, 'with no 24-hour wait, as a changed number would have');

-- A number they chose stays.
insert into public.rider (id, user_id, first_name, last_name, phone, phone_verified_at, payout_msisdn,
                          city_id, vehicle, plate_no, status, activated_at)
values ('c2720000-0000-4000-8000-000000000012', 'c2720000-0000-4000-8000-000000000002',
        '[Second]', '[Rider]', '+254712272012', now(), '+254799272012',
        (select v::uuid from t where k = 'nbo'), 'motorbike', '[P272B]', 'active', now());
select is((select payout_msisdn from public.rider where id = 'c2720000-0000-4000-8000-000000000012'),
  '+254799272012', 'a number the rider chose is kept');

-- Approval is the check: a phone never confirmed by text is used too; a non-Kenyan number is not.
insert into public.rider (id, user_id, first_name, last_name, phone, city_id, vehicle, plate_no,
                          status, activated_at)
values ('c2720000-0000-4000-8000-000000000013', 'c2720000-0000-4000-8000-000000000003',
        '[Third]', '[Rider]', '+254712272013', (select v::uuid from t where k = 'nbo'),
        'motorbike', '[P272C]', 'active', now());
insert into public.rider (id, user_id, first_name, last_name, phone, phone_verified_at, city_id,
                          vehicle, plate_no, status, activated_at)
values ('c2720000-0000-4000-8000-000000000014', 'c2720000-0000-4000-8000-000000000004',
        '[Fourth]', '[Rider]', '+447700272014', now(), (select v::uuid from t where k = 'nbo'),
        'motorbike', '[P272D]', 'active', now());
select is((select payout_msisdn from public.rider where id = 'c2720000-0000-4000-8000-000000000013'),
  '+254712272013', 'a phone never confirmed by text still becomes the M-Pesa number on approval');
select is((select payout_msisdn from public.rider where id = 'c2720000-0000-4000-8000-000000000014'),
  null, 'a non-Kenyan number is not used for M-Pesa');

-- ═══════════════════════════════════════════════ the review rider, at once

update public.rider_rate_card set status = 'archived'
 where city_id = (select v::uuid from t where k = 'nbo') and status = 'current';
insert into public.rider_rate_card (city_id, version, effective_from, status,
  base_per_trip_kes, per_km_after_2km_kes, paid_waiting_per_5min_kes, cancellation_after_pickup_kes)
values ((select v::uuid from t where k = 'nbo'), '[v272]', now() - interval '1 day', 'current',
        150, 20, 10, 100);

update public.merchant set accepts_test_payments = false where accepts_test_payments;
insert into public.merchant (id, legal_name, trading_name, category, contact_name,
                             contact_phone, contact_email, city_id, status, explore_visible,
                             accepting_orders, went_live_at, accepts_test_payments)
values ('a7a7a7a7-1111-4000-8000-000000000001', 'NexG Demo Kitchen', 'NexG Demo Kitchen', 'restaurant',
        '[Contact]', '+254700027210', 'demo272@example.test',
        (select v::uuid from t where k = 'nbo'), 'live', false, true, now(), true);
insert into public.merchant_branch (id, merchant_id, name, address_text, is_primary, latitude, longitude)
values ('a7a7a7a7-2222-4000-8000-000000000001', 'a7a7a7a7-1111-4000-8000-000000000001',
        'Demo kitchen', 'Demo address', true, -1.2676, 36.8108);

-- Offline, with a fresh position in Nairobi; no phone_verified_at, as the seed makes it.
insert into public.rider (id, user_id, first_name, last_name, phone, city_id, vehicle, plate_no,
                          status, presence, activated_at, is_review, last_location, last_location_at, last_seen_at)
values ('c2720000-0000-4000-8000-000000000031', 'c2720000-0000-4000-8000-000000000005',
        'NexG', 'Rider', '+254700027221', (select v::uuid from t where k = 'nbo'),
        'motorbike', '[PLATE272R]', 'active', 'offline', now(), true,
        extensions.st_setsrid(extensions.st_makepoint(36.82, -1.29), 4326)::extensions.geography,
        now(), now());

select is((select payout_msisdn from public.rider where id = 'c2720000-0000-4000-8000-000000000031'),
  '+254700027221', 'the review rider has an M-Pesa number to withdraw to');
select is((select count(*)::int from dispatch.review_demo
            where rider_id = 'c2720000-0000-4000-8000-000000000031'),
  0, 'offline, no demo');

update public.rider set presence = 'online' where id = 'c2720000-0000-4000-8000-000000000031';

select is((select count(*)::int from dispatch.review_demo
            where rider_id = 'c2720000-0000-4000-8000-000000000031'),
  1, 'going online offers a demo at once, without waiting for the timer');
select is((select count(*)::int from dispatch.offer o
            join dispatch.review_demo d on d.order_id = (select j.order_id from dispatch.job j where j.id = o.job_id)
           where o.rider_id = 'c2720000-0000-4000-8000-000000000031' and o.outcome = 'pending'),
  1, 'and it is waiting in their offers');

-- A real rider going online is not given a demo.
update public.rider set presence = 'online' where id = 'c2720000-0000-4000-8000-000000000011';
select is((select count(*)::int from dispatch.review_demo
            where rider_id = 'c2720000-0000-4000-8000-000000000011'),
  0, 'a real rider going online gets no demo');

select * from finish();
rollback;
