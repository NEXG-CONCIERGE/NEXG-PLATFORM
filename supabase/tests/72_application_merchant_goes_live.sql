-- A new-form merchant goes live once its application is approved
-- (20261218000100). Before that migration, the application write guard
-- refused rpc_merchant_go_live for every merchant with an application.
begin;
create extension if not exists pgtap with schema extensions;
select plan(18);

/* Since 20270124000100 (approve first) going live also needs the onboarding
   details, the agreement details and the agreement accepted: this fills them
   in with valid sample answers for the merchant's category. */
create function pg_temp.complete_setup(p_merchant uuid, p_category text, p_user uuid)
returns void language sql as $f$
  insert into public.merchant_onboarding_answer (merchant_id, answers)
  select p_merchant, jsonb_object_agg(f.key,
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
  where f.categories is null or p_category = any (f.categories);
  insert into public.merchant_agreement_party (merchant_id, legal_name, registration_number, kra_pin,
    address, signatory_name, signatory_title, representative_name, representative_title, principal_name)
  values (p_merchant, 'Sample Ltd', 'PVT-AB12CD3', 'P051234567X', 'Moi Avenue, Nairobi',
    'Jane Owner', 'Director', 'Jane Owner', 'Director', 'Jane Owner');
  insert into public.merchant_agreement_acceptance (merchant_id, category, agreement_id, version, accepted_by)
  select p_merchant, p_category, a.id, a.version, p_user
  from public.fn_merchant_agreement_for_category(p_category) a where a.id is not null;
  -- The Data Processing Agreement (20270327000100).
  insert into public.merchant_dpa_acceptance (merchant_id, version, accepted_by, details, reference)
  select p_merchant, (public.fn_merchant_dpa_current_version()).version, p_user, '{}'::jsonb,
    'NXG-DPA-' || upper(left(md5(p_merchant::text), 12));
  -- NexG's signed copies of both (20270387000100: going live needs them).
  insert into public.merchant_agreement_signer (signatory_name, signatory_title,
    representative_name, representative_title, po_box, registered_office, email, phone, website,
    in_room_commission_pct, signature_path, signature_type, signature_sha256)
  select 'Test Signatory', 'Director', 'Test Signatory', 'Director', '100', 'Moi Avenue, Nairobi',
    'legal@example.test', '+254700000000', 'nexg.test', 10,
    'signer/' || gen_random_uuid() || '.png', 'image/png', repeat('a', 64)
  where not exists (select 1 from public.merchant_agreement_signer);
  insert into public.merchant_agreement_signed (merchant_id, acceptance_id, agreement_id, version,
    signer_id, storage_path, sha256, bytes, pages, reference, template_version, effective_on, details)
  select x.merchant_id, x.id, x.agreement_id, x.version,
    (select s.id from public.merchant_agreement_signer s order by s.created_at desc limit 1),
    'signed/' || x.merchant_id || '/' || gen_random_uuid() || '.pdf', repeat('b', 64), 1000, 5,
    'NXG-MA-' || upper(left(md5(x.id::text), 12)), 'test', current_date, '{}'::jsonb
  from public.merchant_agreement_acceptance x where x.merchant_id = p_merchant;
  update public.merchant_dpa_acceptance
  set storage_path = 'dpa/' || merchant_id || '/' || gen_random_uuid() || '.pdf',
      sha256 = repeat('c', 64), bytes = 1000, pages = 4, render_version = 'test',
      signer_id = (select s.id from public.merchant_agreement_signer s order by s.created_at desc limit 1),
      copy_stored_at = now()
  where merchant_id = p_merchant;
$f$;

insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password,
  email_confirmed_at, created_at, updated_at
)
values
  ('00000000-0000-0000-0000-000000000000',
   '71000000-0000-4000-8000-0000000000a1',
   'authenticated', 'authenticated', 'golive.ops@example.test', '', now(), now(), now());

insert into public.staff_user (id, user_id, email, display_name)
values ('71000000-0000-4000-8000-0000000000b1', '71000000-0000-4000-8000-0000000000a1',
        'golive.ops@example.test', 'Go Live Ops');

insert into public.role_grant (staff_user_id, role_id, city_id, granted_by)
select '71000000-0000-4000-8000-0000000000b1', r.id, c.id, '71000000-0000-4000-8000-0000000000b1'
from public.role r cross join public.city c
where r.key = 'merchant_ops' and c.slug = 'nairobi';

-- The merchant row mirrors the application's captured identity, as
-- fn_merchant_application_mirror leaves it.
insert into public.merchant (
  id, legal_name, trading_name, category, subcategory, contact_name, contact_phone,
  contact_email, city_id, status
)
select '71000000-0000-4000-8000-0000000000c1', 'Glow Applied Ltd', 'Glow Applied', 'beauty',
       'makeup', 'Wanjiru Kamau', '+254700000771', 'glow.applied@example.test', c.id, 'under_review'
from public.city c where c.slug = 'nairobi';

-- Since 20270203009700 the main location needs its pin in a served area (Kilimani)
-- and the shop its opening hours.
insert into public.merchant_branch (merchant_id, name, address_text, is_primary, latitude, longitude)
values ('71000000-0000-4000-8000-0000000000c1', 'Main', '[Address]', true, -1.285, 36.780);
insert into public.merchant_hours (merchant_id, day_of_week, opens, closes)
select '71000000-0000-4000-8000-0000000000c1', d, '09:00', '18:00' from generate_series(0, 6) d;
select pg_temp.complete_setup('71000000-0000-4000-8000-0000000000c1', 'beauty', '71000000-0000-4000-8000-0000000000a1');

insert into public.merchant_application (
  merchant_id, revision, payload, review_state, submitted_revision, submitted_at
)
values (
  '71000000-0000-4000-8000-0000000000c1', 1,
  jsonb_build_object(
    'business', jsonb_build_object(
      'name', 'Glow Applied', 'firstName', 'Wanjiru', 'lastName', 'Kamau',
      'phone', '+254700000771', 'email', 'glow.applied@example.test'),
    'categoryId', 'beauty',
    'subcategories', jsonb_build_array('makeup')),
  'pending', 1, now()
);

insert into public.document (
  owner_type, owner_id, requirement_id, storage_path, mime, size_bytes, status,
  reviewed_by, reviewed_at
)
select 'merchant', '71000000-0000-4000-8000-0000000000c1', q.id, 'golive/' || q.id || '.pdf',
       'application/pdf', 1000, 'verified', '71000000-0000-4000-8000-0000000000b1', now()
from public.fn_merchant_required_docs('71000000-0000-4000-8000-0000000000c1') q;

-- -------------------------------------------------------- before approval

select throws_ok(
  $$update public.merchant set status = 'live' where id = '71000000-0000-4000-8000-0000000000c1'$$,
  '42501',
  'Use application commands; operational activation is not available.',
  'nothing makes an unapproved application live directly'
);

set local role authenticated;
set local request.jwt.claims =
  '{"sub":"71000000-0000-4000-8000-0000000000a1","role":"authenticated"}';

select throws_ok(
  $$select public.rpc_merchant_go_live('71000000-0000-4000-8000-0000000000c1', 'Checked')$$,
  '23514',
  'Approve this merchant''s application first (Merchants › Applications). Its current review state is pending.',
  'Take live on a pending application says to approve it first'
);

reset role;

-- --------------------------------------------------------- after approval

update public.merchant_application
set review_state = 'approved', approved_revision = revision,
    reviewed_by = '71000000-0000-4000-8000-0000000000b1', reviewed_at = now()
where merchant_id = '71000000-0000-4000-8000-0000000000c1';

set local role authenticated;
set local request.jwt.claims =
  '{"sub":"71000000-0000-4000-8000-0000000000a1","role":"authenticated"}';

select lives_ok(
  $$select public.rpc_merchant_go_live('71000000-0000-4000-8000-0000000000c1', 'Checked')$$,
  'merchant ops take an approved application live'
);

select lives_ok(
  $$select public.rpc_merchant_set_controls('71000000-0000-4000-8000-0000000000c1',
      p_explore_visible => true)$$,
  'and can show the live merchant in Discovery, as the console does next'
);

reset role;

select is(
  (select status::text from public.merchant where id = '71000000-0000-4000-8000-0000000000c1'),
  'live',
  'the merchant is live'
);

select isnt(
  (select went_live_at from public.merchant where id = '71000000-0000-4000-8000-0000000000c1'),
  null,
  'with the time it went live'
);

select is(
  (select went_live_by from public.merchant where id = '71000000-0000-4000-8000-0000000000c1'),
  '71000000-0000-4000-8000-0000000000b1'::uuid,
  'and who took it live'
);

select is(
  (select explore_visible from public.merchant where id = '71000000-0000-4000-8000-0000000000c1'),
  true,
  'and it is shown in Discovery'
);

select is(
  (select e.before ->> 'status'
   from audit.audit_event e
   where e.action = 'merchant.went_live'
     and e.target_id = '71000000-0000-4000-8000-0000000000c1'),
  'under_review',
  'the audit trail records the status it actually left'
);

select is(
  (select to_status::text from public.merchant_status_change
   where merchant_id = '71000000-0000-4000-8000-0000000000c1'
   order by created_at desc limit 1),
  'live',
  'and the status history has the change'
);

select throws_ok(
  $$update public.merchant set trading_name = 'Forged' where id = '71000000-0000-4000-8000-0000000000c1'$$,
  '42501',
  'Use application commands; operational activation is not available.',
  'a live merchant''s captured identity still cannot be overwritten'
);

select lives_ok(
  $$update public.merchant set accepting_orders = true where id = '71000000-0000-4000-8000-0000000000c1'$$,
  'an approved live merchant may take orders'
);

update public.merchant set accepting_orders = false
where id = '71000000-0000-4000-8000-0000000000c1';

-- ------------------------------------- an edit waiting for review, while live

-- What rpc_merchant_application_save leaves after an approved merchant edits
-- its application: a new revision, pending, not yet resubmitted.
update public.merchant_application
set revision = 2, review_state = 'pending'
where merchant_id = '71000000-0000-4000-8000-0000000000c1';

select lives_ok(
  $$update public.merchant set explore_visible = false where id = '71000000-0000-4000-8000-0000000000c1'$$,
  'a live merchant whose edit waits for review can still be changed'
);

select throws_ok(
  $$update public.merchant set accepting_orders = true where id = '71000000-0000-4000-8000-0000000000c1'$$,
  '42501',
  'Use application commands; operational activation is not available.',
  'but it cannot start taking orders until the edit is approved'
);

set local role authenticated;
set local request.jwt.claims =
  '{"sub":"71000000-0000-4000-8000-0000000000a1","role":"authenticated"}';

select lives_ok(
  $$select public.rpc_merchant_set_deactivated(
      '71000000-0000-4000-8000-0000000000c1', true, 'Checking the new details')$$,
  'staff can still deactivate it'
);

reset role;

select is(
  (select status::text from public.merchant where id = '71000000-0000-4000-8000-0000000000c1'),
  'paused',
  'which pauses it'
);

-- ----------------------------------------- a second merchant, not yet live

insert into public.merchant (
  id, legal_name, trading_name, category, subcategory, contact_name, contact_phone,
  contact_email, city_id, status
)
select '71000000-0000-4000-8000-0000000000c2', 'Glow Edited Ltd', 'Glow Edited', 'beauty',
       'makeup', 'Achieng Otieno', '+254700000772', 'glow.edited@example.test', c.id, 'under_review'
from public.city c where c.slug = 'nairobi';

-- Since 20270203009700 the main location needs its pin in a served area (Kilimani)
-- and the shop its opening hours.
insert into public.merchant_branch (merchant_id, name, address_text, is_primary, latitude, longitude)
values ('71000000-0000-4000-8000-0000000000c2', 'Main', '[Address]', true, -1.285, 36.780);
insert into public.merchant_hours (merchant_id, day_of_week, opens, closes)
select '71000000-0000-4000-8000-0000000000c2', d, '09:00', '18:00' from generate_series(0, 6) d;
select pg_temp.complete_setup('71000000-0000-4000-8000-0000000000c2', 'beauty', '71000000-0000-4000-8000-0000000000a1');

-- Approved at revision 1, then edited: revision 2 waits for review.
insert into public.merchant_application (
  merchant_id, revision, payload, review_state, submitted_revision, submitted_at,
  approved_revision
)
values (
  '71000000-0000-4000-8000-0000000000c2', 2,
  jsonb_build_object(
    'business', jsonb_build_object(
      'name', 'Glow Edited', 'firstName', 'Achieng', 'lastName', 'Otieno',
      'phone', '+254700000772', 'email', 'glow.edited@example.test'),
    'categoryId', 'beauty',
    'subcategories', jsonb_build_array('makeup')),
  'approved', 2, now(), 1
);

insert into public.document (
  owner_type, owner_id, requirement_id, storage_path, mime, size_bytes, status,
  reviewed_by, reviewed_at
)
select 'merchant', '71000000-0000-4000-8000-0000000000c2', q.id, 'golive2/' || q.id || '.pdf',
       'application/pdf', 1000, 'verified', '71000000-0000-4000-8000-0000000000b1', now()
from public.fn_merchant_required_docs('71000000-0000-4000-8000-0000000000c2') q;

set local role authenticated;
set local request.jwt.claims =
  '{"sub":"71000000-0000-4000-8000-0000000000a1","role":"authenticated"}';

select throws_ok(
  $$select public.rpc_merchant_go_live('71000000-0000-4000-8000-0000000000c2', null)$$,
  '23514',
  'Approve this merchant''s application first (Merchants › Applications). Its current review state is a newer revision waiting for review.',
  'an approval of an older revision does not take the merchant live'
);

reset role;

select is(
  (select status::text from public.merchant where id = '71000000-0000-4000-8000-0000000000c2'),
  'under_review',
  'so it stays under review'
);

select * from finish();
rollback;
