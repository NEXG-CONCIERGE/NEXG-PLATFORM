-- The review rider: one Rider app login for Apple's and Google's reviewers.
--
-- While this rider is online in the Rider app, it is offered demo deliveries
-- at a review shop, which the reviewer accepts and walks step by step
-- (20270350000100_review_rider_demo_jobs.sql). The rider search never offers
-- it a real order (rider.is_review), and its pay for test orders is test pay.
-- Needs that migration first: it adds rider.is_review.
--
-- The password is supplied by whoever runs this, as a psql variable. It is
-- not in this file and not in the repository.
--
--   bash scripts/review-rider.sh
--   bash scripts/review-rider.sh --remove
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
   'authenticated', 'authenticated', 'review.rider@nexgapp.com',
   crypt(:'pw', gen_salt('bf')), now(), now(), now(),
   '{"provider":"email","providers":["email"]}'::jsonb,
   '{"full_name":"NexG Rider"}'::jsonb,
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
where u.id = 'a7a7a7a7-0000-4000-8000-000000000001'
on conflict (provider, provider_id) do nothing;

/* Active, on a motorbike, in Nairobi, where the review shops are. The name is
   what the reviewer sees on the order: "NexG Rider". */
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

commit;

select u.email, r.first_name || ' ' || r.last_name as rider, r.status, r.is_review
  from auth.users u join rider r on r.user_id = u.id
 where u.id = 'a7a7a7a7-0000-4000-8000-000000000001';
