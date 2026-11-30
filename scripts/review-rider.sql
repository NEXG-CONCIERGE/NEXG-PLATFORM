-- The Rider app's review accounts, for Apple's and Google's reviewers.
--
--   review.rider@nexg.test      an active rider. While online it is offered
--                                 demo deliveries near wherever the phone is,
--                                 one situation in turn, which the reviewer
--                                 walks step by step.
--   review.applicant@nexg.test  a rider part-way through applying, to walk
--                                 the sign-up screens. Never approved.
--   delete.rider@nexg.test      a rider applicant to try Settings > Delete
--                                 account on (20270359000100), so the other
--                                 two logins survive the review. Deleting it
--                                 removes the login and offboards its rider
--                                 row; running this again brings both back.
--
-- And the demo shop, NexG Demo Kitchen: a test tenant, hidden from Explore,
-- whose branch the demo deliveries move near the reviewer.
--
-- Needs migrations 20270364000100 and 20270364000200 first (and 20270359000100
-- for the delete login, live since 30 Nov 2026). The rider search
-- never offers a review account a real order (rider.is_review), and their pay
-- is test pay.
--
-- The password is supplied by whoever runs this, as a psql variable, and is
-- the same for all three logins. It is not in this file or the repository.
--
--   bash scripts/review-rider.sh
--   bash scripts/review-rider.sh --remove
--
-- The logins are on nexg.test, not nexgapp.com: since 20270351000100 a
-- nexgapp.com login is staff only and can never be a rider.
--
-- Fixed ids with the a7a7a7a7- prefix, so the rows can always be found and
-- removed without guessing.

\set ON_ERROR_STOP on

begin;

insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password,
  email_confirmed_at, created_at, updated_at,
  raw_app_meta_data, raw_user_meta_data,
  confirmation_token, recovery_token,
  email_change, email_change_token_new, email_change_token_current,
  phone_change, phone_change_token, reauthentication_token
)
values
  ('00000000-0000-0000-0000-000000000000',
   'a7a7a7a7-0000-4000-8000-000000000001',
   'authenticated', 'authenticated', 'review.rider@nexg.test',
   crypt(:'pw', gen_salt('bf')), now(), now(), now(),
   '{"provider":"email","providers":["email"]}'::jsonb,
   '{"full_name":"NexG Rider"}'::jsonb,
   '', '', '', '', '', '', '', ''),
  ('00000000-0000-0000-0000-000000000000',
   'a7a7a7a7-0000-4000-8000-000000000002',
   'authenticated', 'authenticated', 'review.applicant@nexg.test',
   crypt(:'pw', gen_salt('bf')), now(), now(), now(),
   '{"provider":"email","providers":["email"]}'::jsonb,
   '{"full_name":"NexG Applicant"}'::jsonb,
   '', '', '', '', '', '', '', ''),
  ('00000000-0000-0000-0000-000000000000',
   'a7a7a7a7-0000-4000-8000-000000000003',
   'authenticated', 'authenticated', 'delete.rider@nexg.test',
   crypt(:'pw', gen_salt('bf')), now(), now(), now(),
   '{"provider":"email","providers":["email"]}'::jsonb,
   '{"full_name":"NexG Delete Test"}'::jsonb,
   '', '', '', '', '', '', '', '')
on conflict (id) do update
  set encrypted_password = excluded.encrypted_password,
      email_confirmed_at = now(),
      updated_at = now();

/* Hosted sign-in needs the identity row too (see scripts/demo-partners.sql). */
insert into auth.identities (
  provider_id, user_id, identity_data, provider,
  last_sign_in_at, created_at, updated_at)
select
  u.id::text, u.id,
  jsonb_build_object('sub', u.id::text, 'email', u.email, 'email_verified', true),
  'email', now(), now(), now()
from auth.users u
where u.id in ('a7a7a7a7-0000-4000-8000-000000000001', 'a7a7a7a7-0000-4000-8000-000000000002',
               'a7a7a7a7-0000-4000-8000-000000000003')
on conflict (provider, provider_id) do nothing;

/* The demo shop: a test tenant, hidden from Explore, so no customer and no
   consumer-app reviewer ever sees it. The demos move its branch. */
insert into merchant (
  id, trading_name, legal_name, contact_name, contact_phone, contact_email,
  category, city_id, status, submitted_at, went_live_at,
  accepting_orders, explore_visible, accepts_test_payments)
select
  'a7a7a7a7-1111-4000-8000-000000000001',
  'NexG Demo Kitchen', 'NexG Demo Kitchen', 'NexG', '+254700000178', 'demo.kitchen@nexg.test',
  'restaurant', c.id, 'live', now(), now(), true, false, true
from city c where c.slug = 'nairobi'
on conflict (id) do update
  set status = 'live', explore_visible = false, accepts_test_payments = true;

insert into merchant_branch (
  id, merchant_id, name, address_text, latitude, longitude, is_primary, source)
values (
  'a7a7a7a7-2222-4000-8000-000000000001', 'a7a7a7a7-1111-4000-8000-000000000001',
  'Demo kitchen', 'Demo address', -1.2676, 36.8108, true, 'manual')
on conflict (id) do nothing;

/* Active, on a motorbike, in Nairobi. The name is what the reviewer sees. */
insert into rider (
  id, user_id, first_name, last_name, phone,
  city_id, vehicle, plate_no, status, submitted_at, activated_at, is_review)
select
  'a7a7a7a7-3333-4000-8000-000000000001',
  'a7a7a7a7-0000-4000-8000-000000000001',
  'NexG', 'Rider', '+254700000177',
  c.id, 'motorbike', 'KDR 177R', 'active', now(), now(), true
from city c where c.slug = 'nairobi'
on conflict (id) do update
  set status = 'active', activated_at = coalesce(rider.activated_at, now()),
      offboarded_at = null, is_review = true;

/* The applicant: has started, has not submitted. */
insert into rider (
  id, user_id, first_name, last_name, phone,
  city_id, vehicle, plate_no, status, is_review)
select
  'a7a7a7a7-3333-4000-8000-000000000002',
  'a7a7a7a7-0000-4000-8000-000000000002',
  'NexG', 'Applicant', '+254700000179',
  c.id, 'motorbike', 'KDR 179R', 'applied', true
from city c where c.slug = 'nairobi'
on conflict (id) do update
  set status = 'applied', submitted_at = null, offboarded_at = null, is_review = true;

/* The account to delete: an applicant, so it is never offered work and has no
   pay, cash or delivery to block the deletion. Deleting it in the app removes
   the login and keeps this row offboarded with its name, phone and plate
   taken out; this puts the login back on the same row. */
insert into rider (
  id, user_id, first_name, last_name, phone,
  city_id, vehicle, plate_no, status, is_review)
select
  'a7a7a7a7-3333-4000-8000-000000000003',
  'a7a7a7a7-0000-4000-8000-000000000003',
  'NexG', 'Delete Test', '+254700000180',
  c.id, 'motorbike', 'KDR 180R', 'applied', true
from city c where c.slug = 'nairobi'
on conflict (id) do update
  set user_id = excluded.user_id, first_name = excluded.first_name,
      last_name = excluded.last_name, phone = excluded.phone,
      plate_no = excluded.plate_no, status = 'applied', status_reason = null,
      presence = 'offline', submitted_at = null, offboarded_at = null,
      is_review = true;

/* The active rider's documents, on file and verified, so its Documents screen
   reads like an approved rider's and not a list of things to upload. They are
   records only: there is no file behind storage_path, so a console reviewer
   opening one sees nothing. The national ID has its two sides. Verified
   documents leave an active rider active (fn_partner_recompute_status). */
insert into document (
  owner_type, owner_id, requirement_id, storage_path, mime, size_bytes,
  issued_at, expires_at, status, reviewed_at, received_via, side)
select 'rider', 'a7a7a7a7-3333-4000-8000-000000000001', q.id,
       'rider/a7a7a7a7-3333-4000-8000-000000000001/review-' || q.kind
         || coalesce('-' || s.side, '') || '.jpg',
       'image/jpeg', 1,
       case when q.has_expiry then current_date end,
       case when q.has_expiry then current_date + interval '2 years' end,
       'verified', now(), 'upload', s.side
  from fn_rider_required_docs('a7a7a7a7-3333-4000-8000-000000000001') q
  left join (values ('front'), ('back')) s(side) on q.kind = 'national_id'
 where not exists (
   select 1 from document d
    where d.owner_type = 'rider'
      and d.owner_id = 'a7a7a7a7-3333-4000-8000-000000000001'
      and d.requirement_id = q.id
      and coalesce(d.side, '-') = coalesce(s.side, '-')
      and d.superseded_at is null);

/* A message waiting in Notifications. */
insert into rider_message (id, rider_id, direction, channel, subject, body)
values ('a7a7a7a7-4444-4000-8000-000000000001', 'a7a7a7a7-3333-4000-8000-000000000001',
        'out', 'in_app', 'Welcome to NexG Rider',
        'This is the review account. Go online to get demo deliveries near you; each one shows a different situation riders meet. Nothing here is a real order or real money.')
on conflict (id) do nothing;

commit;

select u.email, r.first_name || ' ' || r.last_name as rider, r.status, r.is_review
  from auth.users u join rider r on r.user_id = u.id
 where u.id::text like 'a7a7a7a7-0000-%'
 order by u.email;
