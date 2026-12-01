-- The merchant session gate and the operational gate are worked out once per
-- query (20270367000100), and decide exactly what they decided before.
--
-- The two original functions are still defined. Each caller below is checked
-- against every merchant in the database: the rewritten policy expression must
-- give the same answer as the original function, row by row. Then the rows a
-- caller actually reads through row-level security are checked.
--
-- A policy added later with one of the original per-row functions fails the
-- first test: write it as the two halves instead (see the migration).

begin;
create extension if not exists pgtap with schema extensions;
select plan(24);

-- ── no policy asks the session question per row any more

select is(
  (select count(*)::int
     from pg_policy pol,
     lateral (select coalesce(pg_get_expr(pol.polqual, pol.polrelid), '') || ' ' ||
                     coalesce(pg_get_expr(pol.polwithcheck, pol.polrelid), '') as expr) e
    where e.expr ~ 'authz\.merchant_application_(record_session_valid|operational_read_allowed)\('),
  0,
  'No policy calls the per-row session gate or operational gate.');

select is(
  (select count(*)::int
     from pg_policy pol
    where pol.polname = 'merchant_application_session_gate'
      and (pol.polpermissive
           or pg_get_expr(pol.polqual, pol.polrelid) !~
              '^\(\( SELECT authz\.merchant_application_session_valid\(\) AS merchant_application_session_valid\) OR \(NOT authz\.merchant_has_application\((id|merchant_id)\)\)\)$')),
  0,
  'Every session gate is still restrictive and asks the caller''s half once per query.');

select ok(
  (select count(*) > 20
          and bool_or(pol.polrelid = 'public.merchant'::regclass)
          and bool_or(pol.polrelid = 'public.merchant_branch'::regclass)
     from pg_policy pol
    where pol.polname = 'merchant_application_session_gate'),
  'The session gate is still on merchant, merchant_branch and the other merchant tables.');

select is(
  (select count(*)::int
     from pg_policy pol
    where pol.polname = 'merchant_application_operational_gate'
      and (pol.polpermissive
           or pg_get_expr(pol.polqual, pol.polrelid) is distinct from
              '((NOT authz.merchant_has_application(merchant_id)) OR (( SELECT authz.merchant_application_session_operational() AS merchant_application_session_operational) AND authz.merchant_application_is_operational(merchant_id)))')),
  0,
  'Every operational gate is still restrictive and asks the caller''s half once per query.');

select ok(
  (select count(*) > 5 and bool_or(pol.polrelid = 'public."order"'::regclass)
     from pg_policy pol
    where pol.polname = 'merchant_application_operational_gate'),
  'The operational gate is still on order and the other operational tables.');

select is(
  (select count(*)::int
     from pg_policy pol
    where pol.polname in ('merchant_application_session_gate',
                          'merchant_application_operational_gate')
      and pg_get_expr(pol.polwithcheck, pol.polrelid)
          is distinct from pg_get_expr(pol.polqual, pol.polrelid)),
  0,
  'Writes are held to the same rule as reads, as before.');

-- ── fixtures: four merchants, one of each kind the gates tell apart

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, is_anonymous, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', 'c3670000-0000-4000-8000-000000000101',
   'authenticated', 'authenticated', 'owner367@example.test', now(), false, now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'c3670000-0000-4000-8000-000000000102',
   'authenticated', 'authenticated', 'customer367@example.test', now(), false, now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'c3670000-0000-4000-8000-000000000103',
   'authenticated', 'authenticated', null, null, true, now(), now());

-- Fixtures only: the tables' own triggers are not what is under test.
set local session_replication_role = replica;

insert into public.merchant (id, legal_name, trading_name, category, contact_name,
                             contact_phone, contact_email, city_id, status, went_live_at)
values
  ('c3670000-0000-4000-8000-00000000000a', '[Legal 367] legacy', '[Shop 367] legacy', 'restaurant',
   '[Contact]', '+254700036701', 'legacy367@example.test',
   (select id from public.city where slug = 'nairobi'), 'live', now()),
  ('c3670000-0000-4000-8000-00000000000b', '[Legal 367] draft', '[Shop 367] draft', 'restaurant',
   '[Contact]', '+254700036702', 'draft367@example.test',
   (select id from public.city where slug = 'nairobi'), 'documents_pending', null),
  ('c3670000-0000-4000-8000-00000000000c', '[Legal 367] approved', '[Shop 367] approved', 'restaurant',
   '[Contact]', '+254700036703', 'approved367@example.test',
   (select id from public.city where slug = 'nairobi'), 'live', now()),
  ('c3670000-0000-4000-8000-00000000000d', '[Legal 367] paused', '[Shop 367] paused', 'restaurant',
   '[Contact]', '+254700036704', 'paused367@example.test',
   (select id from public.city where slug = 'nairobi'), 'paused', now());

insert into public.merchant_user (merchant_id, user_id, role)
select m.id, 'c3670000-0000-4000-8000-000000000101', 'owner'
  from public.merchant m where m.id::text like 'c3670000-0000-4000-8000-00000000000_';
insert into public.merchant_user (merchant_id, user_id, role)
values ('c3670000-0000-4000-8000-00000000000b', 'c3670000-0000-4000-8000-000000000103', 'owner');

insert into public.merchant_application (merchant_id, payload)
values ('c3670000-0000-4000-8000-00000000000b', '{}'::jsonb);
insert into public.merchant_application (merchant_id, revision, payload, review_state,
  submitted_revision, submitted_at, approved_revision, reviewed_at)
values
  ('c3670000-0000-4000-8000-00000000000c', 1, '{}'::jsonb, 'approved', 1, now(), 1, now()),
  ('c3670000-0000-4000-8000-00000000000d', 1, '{}'::jsonb, 'approved', 1, now(), 1, now());

set local session_replication_role = origin;

-- Sessions: the owner twice (one current, one idle for 20 minutes), a
-- customer, an anonymous applicant and a super admin.
insert into auth.sessions (id, user_id, created_at, updated_at)
values
  ('c3670000-0000-4000-8000-0000000005a1', 'c3670000-0000-4000-8000-000000000101',
   now() - interval '20 minutes', now() - interval '20 minutes'),
  ('c3670000-0000-4000-8000-0000000005a2', 'c3670000-0000-4000-8000-000000000101',
   now() - interval '20 minutes', now() - interval '20 minutes'),
  ('c3670000-0000-4000-8000-0000000005a3', 'c3670000-0000-4000-8000-000000000102',
   now() - interval '20 minutes', now() - interval '20 minutes'),
  ('c3670000-0000-4000-8000-0000000005a4', 'c3670000-0000-4000-8000-000000000103',
   now(), now()),
  ('c3670000-0000-4000-8000-0000000005a5',
   (select su.user_id from public.staff_user su
      join public.role_grant rg on rg.staff_user_id = su.id and rg.revoked_at is null
      join public.role r on r.id = rg.role_id and r.key = 'super_admin'
     where su.status = 'active' limit 1),
   now() - interval '20 minutes', now() - interval '20 minutes');

insert into public.merchant_application_session_activity (session_id, user_id, last_activity_at)
values ('c3670000-0000-4000-8000-0000000005a1', 'c3670000-0000-4000-8000-000000000101', now());

create temp table t_as (who text primary key, claims text);
insert into t_as values
  ('owner, current sign-in',
   '{"sub":"c3670000-0000-4000-8000-000000000101","role":"authenticated","session_id":"c3670000-0000-4000-8000-0000000005a1"}'),
  ('owner, idle sign-in',
   '{"sub":"c3670000-0000-4000-8000-000000000101","role":"authenticated","session_id":"c3670000-0000-4000-8000-0000000005a2"}'),
  ('customer',
   '{"sub":"c3670000-0000-4000-8000-000000000102","role":"authenticated","session_id":"c3670000-0000-4000-8000-0000000005a3"}'),
  ('anonymous applicant',
   '{"sub":"c3670000-0000-4000-8000-000000000103","role":"authenticated","is_anonymous":true,"session_id":"c3670000-0000-4000-8000-0000000005a4"}'),
  ('unknown session',
   '{"sub":"c3670000-0000-4000-8000-000000000102","role":"authenticated","session_id":"c3670000-0000-4000-8000-0000000005ff"}'),
  ('super admin', json_build_object('sub', (select user_id from auth.sessions
      where id = 'c3670000-0000-4000-8000-0000000005a5'), 'role', 'authenticated',
      'session_id', 'c3670000-0000-4000-8000-0000000005a5')::text);
grant select on t_as to authenticated;

/* Merchants where a rewritten expression and the original function disagree
   for whoever is signed in. Read as the table owner, so every merchant is
   compared, not only the ones the caller may see. */
create function pg_temp.session_gate_mismatches() returns integer language sql as $$
  select count(*)::int from public.merchant m
   where authz.merchant_application_record_session_valid(m.id) is distinct from
         ((select authz.merchant_application_session_valid())
            or not authz.merchant_has_application(m.id))
$$;
create function pg_temp.operational_gate_mismatches() returns integer language sql as $$
  select count(*)::int from public.merchant m
   where authz.merchant_application_operational_read_allowed(m.id) is distinct from
         (not authz.merchant_has_application(m.id)
            or ((select authz.merchant_application_session_operational())
                and authz.merchant_application_is_operational(m.id)))
$$;

-- ── the same answer as before, for every merchant, for every kind of caller

select set_config('request.jwt.claims', (select claims from t_as where who = 'owner, current sign-in'), true);
select is(pg_temp.session_gate_mismatches(), 0, 'Session gate unchanged: owner, current sign-in.');
select is(pg_temp.operational_gate_mismatches(), 0, 'Operational gate unchanged: owner, current sign-in.');

select set_config('request.jwt.claims', (select claims from t_as where who = 'owner, idle sign-in'), true);
select is(pg_temp.session_gate_mismatches(), 0, 'Session gate unchanged: owner, idle sign-in.');
select is(pg_temp.operational_gate_mismatches(), 0, 'Operational gate unchanged: owner, idle sign-in.');

select set_config('request.jwt.claims', (select claims from t_as where who = 'customer'), true);
select is(pg_temp.session_gate_mismatches(), 0, 'Session gate unchanged: customer.');
select is(pg_temp.operational_gate_mismatches(), 0, 'Operational gate unchanged: customer.');

select set_config('request.jwt.claims', (select claims from t_as where who = 'anonymous applicant'), true);
select is(pg_temp.session_gate_mismatches(), 0, 'Session gate unchanged: anonymous applicant.');
select is(pg_temp.operational_gate_mismatches(), 0, 'Operational gate unchanged: anonymous applicant.');

select set_config('request.jwt.claims', (select claims from t_as where who = 'unknown session'), true);
select is(pg_temp.session_gate_mismatches(), 0, 'Session gate unchanged: unknown session.');
select is(pg_temp.operational_gate_mismatches(), 0, 'Operational gate unchanged: unknown session.');

select set_config('request.jwt.claims', (select claims from t_as where who = 'super admin'), true);
select is(pg_temp.session_gate_mismatches(), 0, 'Session gate unchanged: super admin.');
select is(pg_temp.operational_gate_mismatches(), 0, 'Operational gate unchanged: super admin.');

-- ── and the fixtures do tell the cases apart (the comparison is not vacuous)

select set_config('request.jwt.claims', (select claims from t_as where who = 'owner, idle sign-in'), true);
select is(
  (select array_agg(right(m.id::text, 1) order by m.id)
     from public.merchant m
    where m.id::text like 'c3670000-0000-4000-8000-00000000000_'
      and ((select authz.merchant_application_session_valid())
             or not authz.merchant_has_application(m.id))),
  array['a'],
  'With an idle sign-in the session gate passes only the merchant that has no application.');

select set_config('request.jwt.claims', (select claims from t_as where who = 'owner, current sign-in'), true);
select is(
  (select array_agg(right(m.id::text, 1) order by m.id)
     from public.merchant m
    where m.id::text like 'c3670000-0000-4000-8000-00000000000_'
      and (not authz.merchant_has_application(m.id)
             or ((select authz.merchant_application_session_operational())
                 and authz.merchant_application_is_operational(m.id)))),
  array['a', 'c'],
  'The operational gate passes the legacy merchant and the approved one, not the draft or the paused one.');

-- ── what each caller actually reads through row-level security

set local role authenticated;

select set_config('request.jwt.claims', (select claims from t_as where who = 'owner, current sign-in'), true);
select is(
  (select count(*)::int from public.merchant where id::text like 'c3670000-0000-4000-8000-00000000000_'),
  4, 'An owner with a current sign-in reads all four of their merchants.');

select set_config('request.jwt.claims', (select claims from t_as where who = 'owner, idle sign-in'), true);
select is(
  (select array_agg(right(id::text, 1) order by id) from public.merchant
    where id::text like 'c3670000-0000-4000-8000-00000000000_'),
  array['a'],
  'The same owner with an idle sign-in reads only the merchant that has no application.');

select set_config('request.jwt.claims', (select claims from t_as where who = 'customer'), true);
select is(
  (select count(*)::int from public.merchant where id::text like 'c3670000-0000-4000-8000-00000000000_'),
  0, 'A customer who belongs to none of them reads none of them.');

select set_config('request.jwt.claims', (select claims from t_as where who = 'super admin'), true);
select is(
  (select count(*)::int from public.merchant where id::text like 'c3670000-0000-4000-8000-00000000000_'),
  4, 'Staff read all four, twenty minutes after signing in.');

reset role;

select * from finish();
rollback;
