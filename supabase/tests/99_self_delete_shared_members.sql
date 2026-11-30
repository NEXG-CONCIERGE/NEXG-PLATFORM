-- A member of a host or a shop can delete their account when someone else still owns it. A host's last owner can too
-- once nothing is open (20270359000100); a shop's last owner is still sent to support.

begin;
create extension if not exists pgtap with schema extensions;
select plan(10);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, created_at, updated_at, is_anonymous)
select '00000000-0000-0000-0000-000000000000', u.id, 'authenticated', 'authenticated', u.email, now(), now(), now(), false
from (values
  ('c3540000-0000-4000-8000-000000000001'::uuid, 'owner-a354@example.test'),   -- host co-owner
  ('c3540000-0000-4000-8000-000000000002'::uuid, 'owner-b354@example.test'),   -- host co-owner
  ('c3540000-0000-4000-8000-000000000003'::uuid, 'manager354@example.test'),   -- host manager
  ('c3540000-0000-4000-8000-000000000004'::uuid, 'solehost354@example.test'),  -- only owner of a host
  ('c3540000-0000-4000-8000-000000000005'::uuid, 'soleshop354@example.test'),  -- only owner of a shop
  ('c3540000-0000-4000-8000-000000000006'::uuid, 'cashier354@example.test')    -- cashier at that shop
) as u (id, email);

insert into public.host (id, kind, display_name, phone, city_id, status, verified_at, went_live_at)
values
  ('c3540000-0000-4000-8000-0000000000a1', 'multi_unit', '[Shared host 354]', '+254700354001',
   (select id from public.city where slug = 'nairobi'), 'live', now(), now()),
  ('c3540000-0000-4000-8000-0000000000a2', 'multi_unit', '[Sole host 354]', '+254700354002',
   (select id from public.city where slug = 'nairobi'), 'live', now(), now());
insert into public.host_user (host_id, user_id, role, accepted_at) values
  ('c3540000-0000-4000-8000-0000000000a1', 'c3540000-0000-4000-8000-000000000001', 'owner', now()),
  ('c3540000-0000-4000-8000-0000000000a1', 'c3540000-0000-4000-8000-000000000002', 'owner', now()),
  ('c3540000-0000-4000-8000-0000000000a1', 'c3540000-0000-4000-8000-000000000003', 'manager', now()),
  ('c3540000-0000-4000-8000-0000000000a2', 'c3540000-0000-4000-8000-000000000004', 'owner', now()),
  ('c3540000-0000-4000-8000-0000000000a2', 'c3540000-0000-4000-8000-000000000003', 'manager', now());

insert into public.merchant (id, legal_name, trading_name, category, contact_name, contact_phone, contact_email, city_id)
values ('c3540000-0000-4000-8000-0000000000b1', '[Shop 354] Ltd', '[Shop 354]', 'restaurant',
        '[Owner]', '+254700354003', 'soleshop354@example.test', (select id from public.city where slug = 'nairobi'));
insert into public.merchant_user (merchant_id, user_id, role) values
  ('c3540000-0000-4000-8000-0000000000b1', 'c3540000-0000-4000-8000-000000000005', 'owner'),
  ('c3540000-0000-4000-8000-0000000000b1', 'c3540000-0000-4000-8000-000000000006', 'cashier');

set local role authenticated;

-- ── hosts

select set_config('request.jwt.claims', '{"sub":"c3540000-0000-4000-8000-000000000003","role":"authenticated"}', true);
select is((public.rpc_my_account_deletion() ->> 'eligible')::boolean, true,
  'A manager, even of a host with one owner, may delete their account.');

select set_config('request.jwt.claims', '{"sub":"c3540000-0000-4000-8000-000000000001","role":"authenticated"}', true);
select is((public.rpc_my_account_deletion() ->> 'eligible')::boolean, true,
  'An owner with a co-owner may delete their account.');

select set_config('request.jwt.claims', '{"sub":"c3540000-0000-4000-8000-000000000004","role":"authenticated"}', true);
select ok(not (public.rpc_my_account_deletion() -> 'blockers' ? 'host_account'),
  'The only owner of a host is no longer sent to support.');
select is((public.rpc_my_account_deletion() ->> 'eligible')::boolean, true,
  'With nothing open, they may delete their account.');

-- ── shops

select set_config('request.jwt.claims', '{"sub":"c3540000-0000-4000-8000-000000000006","role":"authenticated"}', true);
select is((public.rpc_my_account_deletion() ->> 'eligible')::boolean, true,
  'A cashier may delete their account.');

select set_config('request.jwt.claims', '{"sub":"c3540000-0000-4000-8000-000000000005","role":"authenticated"}', true);
select ok(public.rpc_my_account_deletion() -> 'blockers' ? 'business_account',
  'The only owner of a shop is sent to support.');

-- ── the deletion itself

select set_config('request.jwt.claims', '{"sub":"c3540000-0000-4000-8000-000000000003","role":"authenticated"}', true);
select lives_ok($$select public.rpc_my_account_deletion_request()$$, 'The manager deletes their account.');

reset role;
select is((select count(*)::int from auth.users where id = 'c3540000-0000-4000-8000-000000000003'), 0,
  'Their sign-in is gone.');
select is((select count(*)::int from public.host_user where user_id = 'c3540000-0000-4000-8000-000000000003'), 0,
  'They have left both hosts.');
select is((select count(*)::int from public.host_user where host_id = 'c3540000-0000-4000-8000-0000000000a1'), 2,
  'The shared host keeps its two owners.');

select * from finish();
rollback;
