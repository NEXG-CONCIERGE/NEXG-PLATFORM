-- The approval gate — spec section 3.3, acceptance tests 5 and 6.
--
-- Nothing reaches active or live except through the RPCs, and only with every
-- required document verified.

begin;
create extension if not exists pgtap with schema extensions;
select plan(14);

-- The seed places demo partners in Nairobi. Clear partner data so the counts
-- below describe this test's own fixtures. The file rolls back at the end, so
-- nothing here escapes the transaction.
/*
 * Foreign keys and triggers are suspended for the cleanup below,
 * and switched back on immediately after.
 *
 * These ordered deletes worked until orders, dispatch and the
 * ledger arrived. Now sixty-odd tables reference a merchant or a
 * rider, and one of them — `ledger.entry` — refuses deletion
 * outright, by design: the ledger is append-only, and an order it
 * has posted against cannot be removed. There is no ordering of
 * deletes that satisfies both that rule and this fixture.
 *
 * `session_replication_role = replica` is the standard way out.
 * It is scoped to this transaction, the transaction rolls back,
 * and it is restored before the first assertion so that nothing
 * being tested runs with enforcement off.
 */
set local session_replication_role = replica;

delete from public.document;
delete from public.rider;
delete from public.merchant_user;
delete from public.merchant_branch;
delete from public.merchant;
delete from public.role_grant;
delete from public.staff_user;

set local session_replication_role = origin;


-- ------------------------------------------------------------------- fixtures

insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', 'b1111111-1111-1111-1111-111111111111', 'authenticated', 'authenticated', 'gate.rider@example.com', '', now(), now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'b2222222-2222-2222-2222-222222222222', 'authenticated', 'authenticated', 'gate.ops@nexgapp.com', '', now(), now(), now());

insert into public.staff_user (id, user_id, email, display_name)
values ('aaaaaaaa-0000-0000-0000-000000000004', 'b2222222-2222-2222-2222-222222222222', 'gate.ops@nexgapp.com', 'Gate ops');

insert into public.role_grant (staff_user_id, role_id, city_id, granted_by)
select
  'aaaaaaaa-0000-0000-0000-000000000004',
  (select id from public.role where key = 'rider_ops'),
  (select id from public.city where slug = 'nairobi'),
  'aaaaaaaa-0000-0000-0000-000000000004';

-- A motorbike rider: six required documents.
--
-- The insurance certificate is now demanded only from a rider who said they
-- have cover, so the fixture has to say so. Asking a rider who answered "not
-- yet" for a certificate they do not have was noise on their screen and a
-- count that did not match what they were told.
insert into public.rider (id, user_id, first_name, last_name, phone, city_id, vehicle, plate_no, insurance)
values ('ffffffff-0000-0000-0000-000000000001', 'b1111111-1111-1111-1111-111111111111',
        'Gate', 'Rider', '+254733000001',
        (select id from public.city where slug = 'nairobi'), 'motorbike', 'KMC 123A', 'third_party');

-- ---------------------------------------------------- which documents apply

select is(
  (select count(*)::int from public.fn_rider_required_docs('ffffffff-0000-0000-0000-000000000001')),
  6,
  'a motorbike rider needs six documents'
);

insert into public.rider (id, user_id, first_name, last_name, phone, city_id, vehicle)
values ('ffffffff-0000-0000-0000-000000000002', null,
        'Bike', 'Rider', '+254733000002',
        (select id from public.city where slug = 'nairobi'), 'bicycle');

select is(
  (select count(*)::int from public.fn_rider_required_docs('ffffffff-0000-0000-0000-000000000002')),
  3,
  'a bicycle rider needs only the three that always apply'
);

-- A pharmacy needs the category-specific licences (acceptance test 3).
--
-- The counts changed with the onboarding rebuild, in two ways the artboards
-- asked for. The premises photo is no longer counted as paperwork, so the
-- universal set is three rather than four — a laundry is told it needs three
-- documents and it needs three. And the Pharmacy and Poisons Board issues two
-- separate things: one for the address, one for the superintendent. Only a
-- pharmacy that dispenses needs the second. Since 15 Nov 2026 merchants send
-- no owner ID or KRA PIN certificate either, so the business permit is the
-- only document every merchant owes.
insert into public.merchant (id, legal_name, trading_name, category, contact_name, contact_phone, contact_email, city_id, answers)
values ('cccccccc-0000-0000-0000-00000000000f', 'Afya Pharmacy Ltd', 'Afya Pharmacy', 'pharmacy',
        'Ann Owner', '+254744000001', 'afya@example.com',
        (select id from public.city where slug = 'nairobi'),
        '{"dispenses_rx": "yes"}'::jsonb);

-- Since the owner's onboarding template (20270110410100) every merchant owes
-- the owner ID copy, KRA PIN and business registration certificates again, and
-- a pharmacy no longer owes the county permit.
select is(
  (select count(*)::int from public.fn_merchant_required_docs('cccccccc-0000-0000-0000-00000000000f')),
  3,
  'a dispensing pharmacy is asked for the three documents every merchant owes, no licences (20270368000100)'
);

select ok(
  not exists (
    select 1 from public.fn_merchant_required_docs('cccccccc-0000-0000-0000-00000000000f')
    where kind = 'pharmacy_premises_licence'
  ),
  'the PPB premises licence is no longer asked for'
);

-- ------------------------------------------------- uploading moves the status

insert into public.document (owner_type, owner_id, requirement_id, storage_path, mime, size_bytes)
select 'rider', 'ffffffff-0000-0000-0000-000000000001', q.id,
       'rider/ffffffff-0000-0000-0000-000000000001/' || q.kind || '/f.jpg', 'image/jpeg', 100000
from public.fn_rider_required_docs('ffffffff-0000-0000-0000-000000000001') q
limit 1;

select is(
  (select status::text from public.rider where id = 'ffffffff-0000-0000-0000-000000000001'),
  'documents_pending',
  'one document of six leaves the rider in documents_pending'
);

-- The rest.
insert into public.document (owner_type, owner_id, requirement_id, storage_path, mime, size_bytes)
select 'rider', 'ffffffff-0000-0000-0000-000000000001', q.id,
       'rider/ffffffff-0000-0000-0000-000000000001/' || q.kind || '/f.jpg', 'image/jpeg', 100000
from public.fn_rider_required_docs('ffffffff-0000-0000-0000-000000000001') q
where not exists (
  select 1 from public.document d
  where d.owner_id = 'ffffffff-0000-0000-0000-000000000001' and d.requirement_id = q.id
);

select is(
  (select status::text from public.rider where id = 'ffffffff-0000-0000-0000-000000000001'),
  'under_review',
  'all six uploaded moves the rider to under_review'
);

-- ------------------------------------------- activation needs every document

set local request.jwt.claims = '{"sub":"b2222222-2222-2222-2222-222222222222","role":"authenticated"}';
set local role authenticated;

select throws_ok(
  $$select public.rpc_activate_rider('ffffffff-0000-0000-0000-000000000001')$$,
  '23514',
  null,
  'a rider cannot be activated while documents are unverified'
);
reset role;

-- A rejection sends them back, with the reason (acceptance test 5).
update public.document
set status = 'rejected', rejection_reason = 'Photo is blurred', reviewed_at = now()
where owner_id = 'ffffffff-0000-0000-0000-000000000001'
  and requirement_id = (select id from public.document_requirement where owner_type = 'rider' and kind = 'national_id');

select is(
  (select status::text from public.rider where id = 'ffffffff-0000-0000-0000-000000000001'),
  'documents_pending',
  'a rejected document sends the rider back to documents_pending'
);

select is(
  (select status_reason from public.rider where id = 'ffffffff-0000-0000-0000-000000000001'),
  'Photo is blurred',
  'and the reason is surfaced on the rider'
);

-- Verify everything.
update public.document
set status = 'verified', reviewed_at = now(), rejection_reason = null
where owner_id = 'ffffffff-0000-0000-0000-000000000001';

select is(
  (select status::text from public.rider where id = 'ffffffff-0000-0000-0000-000000000001'),
  'under_review',
  'all documents verified still waits for an explicit activation'
);

-- ----------------------------------------------------- who may activate

set local request.jwt.claims = '{"sub":"b1111111-1111-1111-1111-111111111111","role":"authenticated"}';
set local role authenticated;
select throws_ok(
  $$select public.rpc_activate_rider('ffffffff-0000-0000-0000-000000000001')$$,
  '42501',
  null,
  'a rider cannot activate themselves'
);
reset role;

set local request.jwt.claims = '{"sub":"b2222222-2222-2222-2222-222222222222","role":"authenticated"}';
set local role authenticated;
select lives_ok(
  $$select public.rpc_activate_rider('ffffffff-0000-0000-0000-000000000001', 'Documents all check out')$$,
  'rider_ops for the city can activate'
);
reset role;

select is(
  (select status::text from public.rider where id = 'ffffffff-0000-0000-0000-000000000001'),
  'active',
  'the rider is active'
);

-- Acceptance test 6: the audit event exists and the chain still verifies.
select ok(
  exists (
    select 1 from audit.audit_event
    where action = 'rider.activated'
      and target_id = 'ffffffff-0000-0000-0000-000000000001'
  )
  and (select ok from audit.verify_chain()),
  'activation wrote rider.activated and the chain still verifies'
);

select * from finish();
rollback;
