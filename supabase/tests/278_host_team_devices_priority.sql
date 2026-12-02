-- Host team invitations, team changes, priority rules and my devices
-- (20270378000100).

begin;
create extension if not exists pgtap with schema extensions;
select plan(24);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, is_anonymous, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', 'c2780000-0000-4000-8000-000000000001',
   'authenticated', 'authenticated', 'owner278@example.test', now(), false, now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'c2780000-0000-4000-8000-000000000002',
   'authenticated', 'authenticated', 'helper278@example.test', now(), false, now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'c2780000-0000-4000-8000-000000000003',
   'authenticated', 'authenticated', 'stranger278@example.test', now(), false, now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'c2780000-0000-4000-8000-000000000004',
   'authenticated', 'authenticated', 'unconfirmed278@example.test', null, false, now(), now());

insert into public.host (id, kind, display_name, phone, city_id, status, verified_at, went_live_at)
values ('c2780000-0000-4000-8000-0000000000c0', 'multi_unit', '[Host 278]', '+254700278000',
        (select id from public.city where slug = 'nairobi'), 'live', now(), now()),
       ('c2780000-0000-4000-8000-0000000000d0', 'single_unit', '[Other host 278]', '+254700278001',
        (select id from public.city where slug = 'nairobi'), 'live', now(), now());
insert into public.host_user (host_id, user_id, role)
values ('c2780000-0000-4000-8000-0000000000c0', 'c2780000-0000-4000-8000-000000000001', 'owner'),
       ('c2780000-0000-4000-8000-0000000000d0', 'c2780000-0000-4000-8000-000000000003', 'owner');
insert into public.property (id, host_id, slug, name, kind, area, city_id)
values ('c2780000-0000-4000-8000-0000000000c1', 'c2780000-0000-4000-8000-0000000000c0',
        'block-278', '[Block 278]', 'apartment_block', 'Kilimani',
        (select id from public.city where slug = 'nairobi')),
       ('c2780000-0000-4000-8000-0000000000d1', 'c2780000-0000-4000-8000-0000000000d0',
        'block-278b', '[Block 278b]', 'apartment_block', 'Kilimani',
        (select id from public.city where slug = 'nairobi'));
insert into public.unit (id, host_id, property_id, name, label_public, address_line, area,
                         city_id, handoff, status, bedrooms, max_guests, nightly_rate_kes)
values ('c2780000-0000-4000-8000-0000000000c2', 'c2780000-0000-4000-8000-0000000000c0',
        'c2780000-0000-4000-8000-0000000000c1', 'A', 'A', '[Address]', 'Kilimani',
        (select id from public.city where slug = 'nairobi'), 'lockbox', 'live', 1, 2, 7000),
       ('c2780000-0000-4000-8000-0000000000d2', 'c2780000-0000-4000-8000-0000000000d0',
        'c2780000-0000-4000-8000-0000000000d1', 'B', 'B', '[Address]', 'Kilimani',
        (select id from public.city where slug = 'nairobi'), 'lockbox', 'live', 1, 2, 7000);

create temporary table t (k text primary key, v text);
grant all on t to authenticated;

set local role authenticated;

-- ═════════════════════════════════════════ the owner invites

select set_config('request.jwt.claims',
  '{"sub":"c2780000-0000-4000-8000-000000000001","role":"authenticated"}', true);

select throws_ok(
  $$select public.rpc_host_invite_member('c2780000-0000-4000-8000-0000000000c0', 'not-an-email')$$,
  '22023', null, 'an invitation needs an email address');
select throws_ok(
  $$select public.rpc_host_invite_member('c2780000-0000-4000-8000-0000000000c0', 'anita@nexgapp.com')$$,
  '22023', null, 'a nexgapp.com staff email cannot be invited to a host team');
select throws_ok(
  $$select public.rpc_host_invite_member('c2780000-0000-4000-8000-0000000000c0',
      'helper278@example.test', 'manager', array['c2780000-0000-4000-8000-0000000000d2']::uuid[])$$,
  '22023', null, 'a unit of another host cannot be given');

insert into t
select 'invite', (public.rpc_host_invite_member('c2780000-0000-4000-8000-0000000000c0',
  ' Helper278@Example.test ', 'manager',
  array['c2780000-0000-4000-8000-0000000000c2']::uuid[])) ->> 'invite_id';
select isnt((select v from t where k = 'invite'), null, 'the owner invites a manager for one unit');

select throws_ok(
  $$select public.rpc_host_invite_member('c2780000-0000-4000-8000-0000000000c0', 'helper278@example.test')$$,
  '23505', null, 'a second open invitation to the same email is refused');

select is((public.rpc_host_team('c2780000-0000-4000-8000-0000000000c0') -> 'invites' -> 0 ->> 'email'),
  'helper278@example.test', 'the Team list shows the open invitation, in lower case');

-- ═════════════════════════════════════════ only an owner changes the team

select set_config('request.jwt.claims',
  '{"sub":"c2780000-0000-4000-8000-000000000003","role":"authenticated"}', true);
select throws_ok(
  $$select public.rpc_host_invite_member('c2780000-0000-4000-8000-0000000000c0', 'x278@example.test')$$,
  '42501', null, 'somebody from another host cannot invite');
select throws_ok(
  $$select public.rpc_host_team('c2780000-0000-4000-8000-0000000000c0')$$,
  '42501', null, 'nor read the team');
select throws_ok(
  $$select public.rpc_host_priority_rules_set('c2780000-0000-4000-8000-0000000000c0',
      '[{"priority":"high","minutes":5,"label":"Now"}]')$$,
  '42501', null, 'nor change its priority rules');

-- ═════════════════════════════════════════ accepting

select set_config('request.jwt.claims',
  '{"sub":"c2780000-0000-4000-8000-000000000004","role":"authenticated"}', true);
select is((public.rpc_host_invites_accept() ->> 'joined')::int, 0,
  'an unconfirmed email accepts nothing');

select set_config('request.jwt.claims',
  '{"sub":"c2780000-0000-4000-8000-000000000002","role":"authenticated"}', true);
select is((public.rpc_host_invites_accept() ->> 'joined')::int, 1,
  'the invited email joins on sign-in');
select is((public.rpc_host_invites_accept() ->> 'joined')::int, 0, 'and only once');

reset role;
select is((select role from public.host_user
            where host_id = 'c2780000-0000-4000-8000-0000000000c0'
              and user_id = 'c2780000-0000-4000-8000-000000000002'), 'manager',
  'as a manager');
select is((select units from public.host_user
            where host_id = 'c2780000-0000-4000-8000-0000000000c0'
              and user_id = 'c2780000-0000-4000-8000-000000000002'),
  array['c2780000-0000-4000-8000-0000000000c2']::uuid[], 'limited to the one unit');
set local role authenticated;

select throws_ok(
  $$select public.rpc_host_member_remove('c2780000-0000-4000-8000-0000000000c0',
      'c2780000-0000-4000-8000-000000000001')$$,
  '42501', null, 'a manager cannot remove the owner');

-- ═════════════════════════════════════════ the owner changes and removes

select set_config('request.jwt.claims',
  '{"sub":"c2780000-0000-4000-8000-000000000001","role":"authenticated"}', true);

select ok(public.rpc_host_team('c2780000-0000-4000-8000-0000000000c0') -> 'members'
  @> '[{"email":"helper278@example.test","role":"manager"}]',
  'the Team list shows the new member''s email');

select throws_ok(
  $$select public.rpc_host_member_update('c2780000-0000-4000-8000-0000000000c0',
      'c2780000-0000-4000-8000-000000000001', 'manager')$$,
  '23514', null, 'the last owner cannot step down');

select lives_ok(
  $$select public.rpc_host_member_update('c2780000-0000-4000-8000-0000000000c0',
      'c2780000-0000-4000-8000-000000000002', 'manager', null)$$,
  'the owner gives the manager every unit');

reset role;
select is((select units from public.host_user
            where host_id = 'c2780000-0000-4000-8000-0000000000c0'
              and user_id = 'c2780000-0000-4000-8000-000000000002'), null::uuid[],
  'every unit is stored as null');
set local role authenticated;

select lives_ok(
  $$select public.rpc_host_member_remove('c2780000-0000-4000-8000-0000000000c0',
      'c2780000-0000-4000-8000-000000000002')$$,
  'the owner removes the manager');

-- ═════════════════════════════════════════ priority rules

select throws_ok(
  $$select public.rpc_host_priority_rules_set('c2780000-0000-4000-8000-0000000000c0',
      '[{"priority":"high","minutes":0,"label":"Now"}]')$$,
  '22023', null, 'a reply time under a minute is refused');
select lives_ok(
  $$select public.rpc_host_priority_rules_set('c2780000-0000-4000-8000-0000000000c0',
      '[{"priority":"high","minutes":10,"label":"Urgent"},{"priority":"low","minutes":300,"label":"Later"}]')$$,
  'the owner saves priority rules');
select is((select minutes from public.host_priority_rule
            where host_id = 'c2780000-0000-4000-8000-0000000000c0' and priority = 'high'), 10,
  'the rule is stored');

-- ═════════════════════════════════════════ my devices

select is(jsonb_typeof(public.rpc_host_my_sessions()), 'array',
  'my devices is a list (empty with no sessions)');

select * from finish();
rollback;
