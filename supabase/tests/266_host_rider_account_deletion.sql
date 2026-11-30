-- Hosts and riders delete their account in the app once nothing is open (20270359000100, owner 30 Nov 2026).
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;

select plan(22);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, created_at, updated_at, is_anonymous)
select '00000000-0000-0000-0000-000000000000', u.id, 'authenticated', 'authenticated', u.email, now(), now(), now(), false
from (values
  ('c2660000-0000-4000-8000-000000000001'::uuid, 'busyhost266@example.test'),  -- host with a guest arriving
  ('c2660000-0000-4000-8000-000000000002'::uuid, 'quiethost266@example.test'), -- host with nothing open
  ('c2660000-0000-4000-8000-000000000003'::uuid, 'cohost266@example.test'),    -- one of two sign-ins of a host
  ('c2660000-0000-4000-8000-000000000004'::uuid, 'partner266@example.test'),   -- the other one
  ('c2660000-0000-4000-8000-000000000005'::uuid, 'busyrider266@example.test'), -- rider on a delivery
  ('c2660000-0000-4000-8000-000000000006'::uuid, 'cashrider266@example.test'), -- rider holding cash
  ('c2660000-0000-4000-8000-000000000007'::uuid, 'idlerider266@example.test')  -- rider with nothing open
) as u (id, email);

create function pg_temp.add_host(p_n int, p_user text, p_stay boolean) returns void language plpgsql as $$
declare
  v_host uuid := ('c2660000-0000-4000-8000-0000000001' || lpad(p_n::text, 2, '0'))::uuid;
  v_prop uuid := ('c2660000-0000-4000-8000-0000000002' || lpad(p_n::text, 2, '0'))::uuid;
  v_unit uuid := ('c2660000-0000-4000-8000-0000000003' || lpad(p_n::text, 2, '0'))::uuid;
begin
  insert into public.host (id, kind, display_name, phone, city_id, status, verified_at, went_live_at)
  values (v_host, 'multi_unit', '[Host 266-' || p_n || ']', '+25470026600' || p_n,
          (select id from public.city where slug = 'nairobi'), 'live', now(), now());
  insert into public.property (id, host_id, slug, name, kind, area, city_id, listed, listed_at)
  values (v_prop, v_host, 'block-266-' || p_n, '[Block 266]', 'apartment_block', 'Kilimani',
          (select id from public.city where slug = 'nairobi'), true, now());
  insert into public.unit (id, host_id, property_id, name, label_public, address_line, area,
                           city_id, handoff, status, listed, bedrooms, max_guests, nightly_rate_kes)
  values (v_unit, v_host, v_prop, 'A', 'A', '[Address]', 'Kilimani',
          (select id from public.city where slug = 'nairobi'), 'lockbox', 'live', true, 1, 2, 7000);
  insert into public.host_user (host_id, user_id, role, units, accepted_at) values (v_host, p_user::uuid, 'owner', null, now());
  if p_stay then
    insert into public.stay (id, host_id, property_id, unit_id, guest_first_name, check_in, check_out, source, status)
    values (('c2660000-0000-4000-8000-0000000004' || lpad(p_n::text, 2, '0'))::uuid, v_host, v_prop, v_unit, 'Gita',
            now() + interval '3 days', now() + interval '5 days', 'nexg', 'booked');
  end if;
end $$;
select pg_temp.add_host(1, 'c2660000-0000-4000-8000-000000000001', true);
select pg_temp.add_host(2, 'c2660000-0000-4000-8000-000000000002', false);
select pg_temp.add_host(3, 'c2660000-0000-4000-8000-000000000003', true);
insert into public.host_user (host_id, user_id, role, units, accepted_at)
values ('c2660000-0000-4000-8000-000000000103', 'c2660000-0000-4000-8000-000000000004', 'owner', null, now());

insert into public.rider (id, user_id, first_name, last_name, phone, city_id, vehicle, plate_no, status, activated_at)
select r.id, r.user_id, '[Rider]', '[266]', r.phone, (select id from public.city where slug = 'nairobi'),
       'motorbike', '[PLATE266]', 'active', now()
from (values
  ('c2660000-0000-4000-8000-000000000505'::uuid, 'c2660000-0000-4000-8000-000000000005'::uuid, '+254700266105'),
  ('c2660000-0000-4000-8000-000000000506'::uuid, 'c2660000-0000-4000-8000-000000000006'::uuid, '+254700266106'),
  ('c2660000-0000-4000-8000-000000000507'::uuid, 'c2660000-0000-4000-8000-000000000007'::uuid, '+254700266107')
) as r (id, user_id, phone);

insert into public.merchant (id, legal_name, trading_name, category, contact_name, contact_phone, contact_email,
  city_id, status, went_live_at)
values ('c2660000-0000-4000-8000-0000000006aa', '[Legal 266] Ltd', '[Shop 266]', 'restaurant', '[Contact]',
        '+254700026600', 'shop266@example.test', (select id from public.city where slug = 'nairobi'), 'live', now());
insert into public.guest (id, user_id, phone, name)
values ('c2660000-0000-4000-8000-0000000006bb', null, '+254700266200', '[Guest 266]');
insert into public.order (id, reference, guest_id, merchant_id, city_id, channel, dropoff_label, dropoff_point,
  stage, payment_method, payment_status, subtotal_cents, delivery_fee_cents, service_fee_cents, total_cents, currency,
  rider_id)
values ('c2660000-0000-4000-8000-0000000006cc', 'DEL-266-01', 'c2660000-0000-4000-8000-0000000006bb',
  'c2660000-0000-4000-8000-0000000006aa', (select id from public.city where slug = 'nairobi'), 'web', '[Home]',
  extensions.st_setsrid(extensions.st_makepoint(36.78, -1.29), 4326)::extensions.geography,
  'picked_up', 'card', 'paid', 50000, 10000, 2500, 62500, 'KES', 'c2660000-0000-4000-8000-000000000505');
update public.rider set presence = 'on_trip' where id = 'c2660000-0000-4000-8000-000000000505';
update public.rider set cash_on_hand = 1500 where id = 'c2660000-0000-4000-8000-000000000506';

create function pg_temp.as_user(p_user text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true)
$$;
set local role authenticated;

-- ── hosts

select pg_temp.as_user('c2660000-0000-4000-8000-000000000001');
select is((public.rpc_my_account_deletion() ->> 'eligible')::boolean, false, 'A host with a guest arriving waits.');
select ok(public.rpc_my_account_deletion() -> 'blockers' ? 'host_upcoming_stay', 'And is told why.');
select ok(not (public.rpc_my_account_deletion() -> 'blockers' ?| array['host_account', 'business_account']),
  'A host is no longer sent to support.');
select throws_ok($$select public.rpc_my_account_deletion_request()$$, '23514', null, 'Asking anyway is refused.');

select pg_temp.as_user('c2660000-0000-4000-8000-000000000003');
select is((public.rpc_my_account_deletion() ->> 'eligible')::boolean, true,
  'A host''s stays do not hold back one of its several sign-ins.');

select pg_temp.as_user('c2660000-0000-4000-8000-000000000002');
select is(public.rpc_my_account_deletion() -> 'blockers', '{}'::jsonb, 'A host with nothing open may go.');
select is(public.rpc_my_account_deletion_request() ->> 'status', 'fulfilled', 'And is deleted on the spot.');

reset role;
select is((select count(*)::int from auth.users where id = 'c2660000-0000-4000-8000-000000000002'), 0, 'The sign-in is gone.');
select is((select status::text from public.host where id = 'c2660000-0000-4000-8000-000000000102'), 'offboarded',
  'Its host is closed.');
select is((select listed from public.property where id = 'c2660000-0000-4000-8000-000000000202'), false,
  'Its property is taken down.');
select ok((select not listed and status = 'archived' from public.unit where id = 'c2660000-0000-4000-8000-000000000302'),
  'And its unit.');

set local role authenticated;
select pg_temp.as_user('c2660000-0000-4000-8000-000000000003');
select is(public.rpc_my_account_deletion_request() ->> 'status', 'fulfilled', 'A co-host leaves.');
reset role;
select is((select status::text from public.host where id = 'c2660000-0000-4000-8000-000000000103'), 'live',
  'Their host stays live for the other sign-in.');
select is((select listed from public.unit where id = 'c2660000-0000-4000-8000-000000000303'), true, 'With its listing.');

-- ── riders

set local role authenticated;
select pg_temp.as_user('c2660000-0000-4000-8000-000000000005');
select ok(public.rpc_my_account_deletion() -> 'blockers' ? 'rider_active_delivery', 'A rider on a delivery waits.');
select ok(not (public.rpc_my_account_deletion() -> 'blockers' ? 'business_account'), 'A rider is no longer sent to support.');

select pg_temp.as_user('c2660000-0000-4000-8000-000000000006');
select ok(public.rpc_my_account_deletion() -> 'blockers' ? 'rider_cash_on_hand', 'A rider holding cash hands it in first.');

select pg_temp.as_user('c2660000-0000-4000-8000-000000000007');
select is(public.rpc_my_account_deletion() -> 'blockers', '{}'::jsonb, 'A rider with nothing open may go.');
select ok(public.rpc_my_account_deletion() -> 'kept' @> '["Your deliveries, earnings and payouts, for 7 years as Kenyan tax law requires"]',
  'And is told what is kept.');
select is(public.rpc_my_account_deletion_request() ->> 'status', 'fulfilled', 'And is deleted on the spot.');
reset role;
select ok((select status = 'offboarded' and user_id is null and first_name = '[Deleted rider]' and email is null
                    and phone <> '+254700266107'
               from public.rider where id = 'c2660000-0000-4000-8000-000000000507'),
  'The rider profile is offboarded, without a sign-in or who they were.');
select is((select count(*)::int from auth.users where id = 'c2660000-0000-4000-8000-000000000007'), 0, 'The sign-in is gone.');

select * from finish();
rollback;
