-- Simple merchant onboarding (20270387000100, owner 3 Dec 2026): sending the
-- registration opens the workspace; going live needs both signed copies.
begin;
create extension if not exists pgtap with schema extensions;
select plan(12);

insert into auth.users (instance_id, id, aud, role, email, encrypted_password,
  email_confirmed_at, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', '29000000-0000-4000-8000-0000000000a1',
   'authenticated', 'authenticated', 'simple.ops@example.test', '', now(), now(), now()),
  ('00000000-0000-0000-0000-000000000000', '29000000-0000-4000-8000-0000000000a2',
   'authenticated', 'authenticated', 'simple.owner@example.test', '', now(), now(), now());

insert into public.staff_user (id, user_id, email, display_name)
values ('29000000-0000-4000-8000-0000000000b1', '29000000-0000-4000-8000-0000000000a1',
        'simple.ops@example.test', 'Simple Ops');
insert into public.role_grant (staff_user_id, role_id, city_id, granted_by)
select '29000000-0000-4000-8000-0000000000b1', r.id, c.id, '29000000-0000-4000-8000-0000000000b1'
from public.role r cross join public.city c
where r.key = 'merchant_ops' and c.slug = 'nairobi';

insert into public.merchant (id, legal_name, trading_name, category, subcategory, contact_name,
  contact_phone, contact_email, city_id, status)
select '29000000-0000-4000-8000-0000000000c1', 'Simple Glow Ltd', 'Simple Glow', 'beauty', 'makeup',
  'Achieng Otieno', '+254700000290', 'simple.glow@example.test', c.id, 'under_review'
from public.city c where c.slug = 'nairobi';
insert into public.merchant_user (merchant_id, user_id, role)
values ('29000000-0000-4000-8000-0000000000c1', '29000000-0000-4000-8000-0000000000a2', 'owner');

insert into public.merchant_application (merchant_id, revision, payload, review_state)
values ('29000000-0000-4000-8000-0000000000c1', 1,
  jsonb_build_object('business', jsonb_build_object('name', 'Simple Glow',
      'firstName', 'Achieng', 'lastName', 'Otieno', 'phone', '+254700000290',
      'email', 'simple.glow@example.test'),
    'categoryId', 'beauty', 'subcategories', jsonb_build_array('makeup')), 'draft');

-- ------------------------------------------------------------ 1. sending opens the workspace

-- What rpc_merchant_application_submit writes.
update public.merchant_application
set submitted_revision = revision, submitted_at = now(), review_state = 'pending'
where merchant_id = '29000000-0000-4000-8000-0000000000c1';

select results_eq(
  $$select review_state, approved_revision, reviewed_by from public.merchant_application
    where merchant_id = '29000000-0000-4000-8000-0000000000c1'$$,
  $$values ('approved'::text, 1::bigint, null::uuid)$$,
  'sending the registration approves the application at once, with no staff member'
);

select ok(
  exists (select 1 from public.user_notification n
          where n.user_id = '29000000-0000-4000-8000-0000000000a2'
            and n.title like '%workspace is ready'),
  'the owner is told the workspace is ready'
);

select ok(
  authz.merchant_application_is_operational('29000000-0000-4000-8000-0000000000c1'),
  'the business is operational for its own team'
);

-- A change after sending, then sending again: approved again, no staff.
update public.merchant_application set revision = 2, review_state = 'draft'
where merchant_id = '29000000-0000-4000-8000-0000000000c1';
select ok(
  public.fn_merchant_go_live_missing('29000000-0000-4000-8000-0000000000c1')
    @> '[{"key":"application","who":"merchant"}]'::jsonb,
  'an unsent change is the merchant''s step'
);
update public.merchant_application
set submitted_revision = revision, submitted_at = now(), review_state = 'pending'
where merchant_id = '29000000-0000-4000-8000-0000000000c1';
select is(
  (select approved_revision from public.merchant_application
   where merchant_id = '29000000-0000-4000-8000-0000000000c1'),
  2::bigint,
  'sending it again opens it again'
);

-- ------------------------------------------------------------ 2. going live needs both signatures

insert into public.merchant_branch (merchant_id, name, address_text, is_primary, latitude, longitude)
values ('29000000-0000-4000-8000-0000000000c1', 'Main', '[Address]', true, -1.285, 36.780);
insert into public.merchant_hours (merchant_id, day_of_week, opens, closes)
select '29000000-0000-4000-8000-0000000000c1', d, '09:00', '18:00' from generate_series(0, 6) d;
insert into public.merchant_onboarding_answer (merchant_id, answers)
select '29000000-0000-4000-8000-0000000000c1', jsonb_object_agg(f.key,
  case f.type
    when 'yes_no' then '"yes"'::jsonb
    when 'date' then '"2030-01-01"'::jsonb
    when 'select' then f.options -> 0 -> 'value'
    when 'rows' then jsonb_build_array((select jsonb_object_agg(col ->> 'key',
        case when col ->> 'type' = 'date' then '2030-01-01'
             else coalesce(col ->> 'placeholder', 'Sample value') end)
      from jsonb_array_elements(f.columns) col))
    else to_jsonb(coalesce(f.placeholder, 'Sample value'))
  end)
from public.merchant_onboarding_field f
where f.categories is null or 'beauty' = any (f.categories);
insert into public.merchant_agreement_party (merchant_id, legal_name, registration_number, kra_pin,
  address, signatory_name, signatory_title, representative_name, representative_title, principal_name)
values ('29000000-0000-4000-8000-0000000000c1', 'Simple Glow Ltd', 'PVT-AB12CD3', 'P051234567X',
  'Moi Avenue, Nairobi', 'Achieng Otieno', 'Director', 'Achieng Otieno', 'Director', 'Achieng Otieno');
insert into public.merchant_agreement_acceptance (merchant_id, category, agreement_id, version, accepted_by)
select '29000000-0000-4000-8000-0000000000c1', 'beauty', a.id, a.version,
  '29000000-0000-4000-8000-0000000000a2'
from public.fn_merchant_agreement_for_category('beauty') a where a.id is not null;
insert into public.merchant_dpa_acceptance (merchant_id, version, accepted_by, details, reference)
values ('29000000-0000-4000-8000-0000000000c1', (public.fn_merchant_dpa_current_version()).version,
  '29000000-0000-4000-8000-0000000000a2', '{}'::jsonb, 'NXG-DPA-SIMPLEGLW290');
insert into public.document (owner_type, owner_id, requirement_id, storage_path, mime, size_bytes,
  status, reviewed_by, reviewed_at)
select 'merchant', '29000000-0000-4000-8000-0000000000c1', q.id, 'simple/' || q.id || '.pdf',
  'application/pdf', 1000, 'verified', '29000000-0000-4000-8000-0000000000b1', now()
from public.fn_merchant_required_docs('29000000-0000-4000-8000-0000000000c1') q;

select is(
  (select jsonb_agg(i ->> 'key' order by i ->> 'key')
   from jsonb_array_elements(public.fn_merchant_go_live_missing('29000000-0000-4000-8000-0000000000c1')) i),
  '["agreement_signed", "dpa_signed"]'::jsonb,
  'with everything in, only NexG''s two signatures are left'
);
select is(
  (select count(*)::int
   from jsonb_array_elements(public.fn_merchant_go_live_missing('29000000-0000-4000-8000-0000000000c1')) i
   where i ->> 'who' = 'nexg'),
  2,
  'both are NexG''s'
);

set local role authenticated;
set local request.jwt.claims = '{"sub":"29000000-0000-4000-8000-0000000000a1","role":"authenticated"}';
select throws_like(
  $$select public.rpc_merchant_go_live('29000000-0000-4000-8000-0000000000c1', 'Checked')$$,
  'Not ready to go live yet. Still open: NexG signs your merchant agreement; NexG signs your data processing agreement.',
  'a business cannot go live unsigned'
);
reset role;

-- NexG signs the agreement only: still not live.
insert into public.merchant_agreement_signer (signatory_name, signatory_title, representative_name,
  representative_title, po_box, registered_office, email, phone, website, in_room_commission_pct,
  signature_path, signature_type, signature_sha256)
values ('Test Signatory', 'Director', 'Test Signatory', 'Director', '100', 'Moi Avenue, Nairobi',
  'legal@example.test', '+254700000000', 'nexg.test', 10,
  'signer/29000000-0000-4000-8000-0000000000d1.png', 'image/png', repeat('a', 64));
insert into public.merchant_agreement_signed (merchant_id, acceptance_id, agreement_id, version,
  signer_id, storage_path, sha256, bytes, pages, reference, template_version, effective_on, details)
select x.merchant_id, x.id, x.agreement_id, x.version,
  (select s.id from public.merchant_agreement_signer s order by s.created_at desc limit 1),
  'signed/29000000-0000-4000-8000-0000000000c1/29000000-0000-4000-8000-0000000000e1.pdf',
  repeat('b', 64), 1000, 5, 'NXG-MA-SIMPLE290A', 'test', current_date, '{}'::jsonb
from public.merchant_agreement_acceptance x
where x.merchant_id = '29000000-0000-4000-8000-0000000000c1';

select is(
  (select jsonb_agg(i ->> 'key')
   from jsonb_array_elements(public.fn_merchant_go_live_missing('29000000-0000-4000-8000-0000000000c1')) i),
  '["dpa_signed"]'::jsonb,
  'after the agreement, only the DPA is left'
);

update public.merchant_dpa_acceptance
set storage_path = 'dpa/29000000-0000-4000-8000-0000000000c1/29000000-0000-4000-8000-0000000000e2.pdf',
    sha256 = repeat('c', 64), bytes = 1000, pages = 4, render_version = 'test',
    signer_id = (select s.id from public.merchant_agreement_signer s order by s.created_at desc limit 1),
    copy_stored_at = now()
where merchant_id = '29000000-0000-4000-8000-0000000000c1';

select is(
  public.fn_merchant_go_live_missing('29000000-0000-4000-8000-0000000000c1'),
  '[]'::jsonb,
  'both signed: nothing left'
);

set local role authenticated;
set local request.jwt.claims = '{"sub":"29000000-0000-4000-8000-0000000000a1","role":"authenticated"}';
select lives_ok(
  $$select public.rpc_merchant_go_live('29000000-0000-4000-8000-0000000000c1', 'Signed and approved')$$,
  'staff approve: the business goes live'
);
reset role;

select is(
  (select status::text from public.merchant where id = '29000000-0000-4000-8000-0000000000c1'),
  'live',
  'the business is live'
);

select * from finish();
rollback;
