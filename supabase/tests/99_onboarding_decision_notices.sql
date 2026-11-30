-- Onboarding notices and a declined host applying again (20270349000100).

begin;
create extension if not exists pgtap with schema extensions;
select plan(16);

create function pg_temp.as_user(p_sub text) returns void language sql as $f$
  select set_config('request.jwt.claims', json_build_object('sub', p_sub, 'role', 'authenticated')::text, true)
$f$;
create function pg_temp.bells(p_user text, p_kind text) returns integer language sql as $f$
  select count(*)::int from public.user_notification where user_id = p_user::uuid and kind = p_kind
$f$;

insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
select '00000000-0000-0000-0000-000000000000', u.id, 'authenticated', 'authenticated', u.email, '', now(), now(), now()
from (values
  ('a3480000-0000-4000-8000-0000000000a1'::uuid, 'owner348@test.local'),
  ('a3480000-0000-4000-8000-0000000000a2'::uuid, 'ops348@test.local'),
  ('a3480000-0000-4000-8000-0000000000a3'::uuid, 'staffonly348@test.local'),
  ('a3480000-0000-4000-8000-0000000000a4'::uuid, 'host348@test.local'),
  ('a3480000-0000-4000-8000-0000000000a5'::uuid, 'livehost348@test.local')
) as u (id, email);

insert into public.staff_user (id, user_id, email, display_name) values
  ('a3480000-0000-4000-8000-0000000000b2', 'a3480000-0000-4000-8000-0000000000a2', 'ops348@test.local', 'Ops 348');
insert into public.role_grant (staff_user_id, role_id, city_id, granted_by, approved_by)
select 'a3480000-0000-4000-8000-0000000000b2', r.id, null,
       '00000000-0000-4000-8000-00000000000a', '00000000-0000-4000-8000-00000000000b'
from public.role r where r.key = 'merchant_ops';

insert into public.merchant (id, legal_name, trading_name, category, contact_name, contact_phone,
  contact_email, city_id, status)
values ('a3480000-0000-4000-8000-0000000000c1', 'Glow Salon 348 Limited', 'Glow 348', 'beauty',
  'Njeri Owner', '+254712348001', 'salon348@shop.example',
  (select id from public.city where slug = 'nairobi'), 'under_review');
insert into public.merchant_user (merchant_id, user_id, role) values
  ('a3480000-0000-4000-8000-0000000000c1', 'a3480000-0000-4000-8000-0000000000a1', 'owner');

insert into public.merchant_application (merchant_id, payload, review_state)
/* The payload must match the merchant row, or the application write guard
   refuses every later write to this merchant. */
values ('a3480000-0000-4000-8000-0000000000c1',
        '{"business":{"name":"Glow 348","firstName":"Njeri","lastName":"Owner","phone":"+254712348001","email":"salon348@shop.example"},"categoryId":"beauty"}'::jsonb,
        'pending');

-- ------------------------------------------------------------ 1. decisions

update public.merchant_application
   set review_state = 'changes_requested', review_reason = 'Add the shop''s street address.'
 where merchant_id = 'a3480000-0000-4000-8000-0000000000c1';
select is(pg_temp.bells('a3480000-0000-4000-8000-0000000000a1', 'merchant.application_changes_requested'), 1,
  'Changes requested: the owner gets a bell.');
select ok((select body like '%street address%' from public.user_notification
            where user_id = 'a3480000-0000-4000-8000-0000000000a1'
              and kind = 'merchant.application_changes_requested'),
  'It says what to change.');
select ok(exists (select 1 from public.notification_email_kind
                   where kind = 'merchant.application_changes_requested' and enabled),
  'And it is emailed.');

update public.merchant_application set review_state = 'pending', review_reason = null
 where merchant_id = 'a3480000-0000-4000-8000-0000000000c1';
update public.merchant_application
   set review_state = 'rejected', review_reason = 'We cannot verify the business.'
 where merchant_id = 'a3480000-0000-4000-8000-0000000000c1';
select is(pg_temp.bells('a3480000-0000-4000-8000-0000000000a1', 'merchant.application_rejected'), 1,
  'Rejected: the owner gets a bell.');
select is((select href from public.user_notification
            where user_id = 'a3480000-0000-4000-8000-0000000000a1'
              and kind = 'merchant.application_rejected'), '/merchants/decision',
  'It opens the decision page.');
select ok(exists (select 1 from public.notification_email_kind
                   where kind = 'merchant.application_rejected' and enabled),
  'And it is emailed.');

update public.merchant_application set review_state = 'rejected', updated_at = now()
 where merchant_id = 'a3480000-0000-4000-8000-0000000000c1';
select is(pg_temp.bells('a3480000-0000-4000-8000-0000000000a1', 'merchant.application_rejected'), 1,
  'Saving the same decision again sends nothing new.');

-- ------------------------------------------------------------ 2. documents sent back

insert into public.document (id, owner_type, owner_id, requirement_id, storage_path, mime, size_bytes)
select 'a3480000-0000-4000-8000-0000000000d1', 'merchant', 'a3480000-0000-4000-8000-0000000000c1',
       r.id, 'merchant/a348/permit.pdf', 'application/pdf', 1000
from public.document_requirement r limit 1;

select pg_temp.as_user('a3480000-0000-4000-8000-0000000000a2');
select lives_ok($$
  select public.rpc_merchant_return_to_applicant('a3480000-0000-4000-8000-0000000000c1',
    '{"a3480000-0000-4000-8000-0000000000d1": "The permit photo is blurred."}'::jsonb)
$$, 'Staff send a document back.');
select is(pg_temp.bells('a3480000-0000-4000-8000-0000000000a1', 'merchant.documents_returned'), 1,
  'The owner gets a bell.');
select ok((select body like '%permit photo is blurred%' from public.user_notification
            where user_id = 'a3480000-0000-4000-8000-0000000000a1'
              and kind = 'merchant.documents_returned'),
  'It gives the reason.');
select is((select status::text from public.document where id = 'a3480000-0000-4000-8000-0000000000d1'),
  'rejected', 'The document is marked for a new copy, as before.');
select is((select count(*)::int from public.notification where kind = 'merchant_returned'), 0,
  'No notification without a recipient is queued any more.');

-- ------------------------------------------------------------ 3. declined host

insert into public.host (id, kind, display_name, phone, city_id, status, status_reason, rejected_at, submitted_at)
values ('a3480000-0000-4000-8000-0000000000e1', 'single_unit', '[Host 348]', '+254700348000',
        (select id from public.city where slug = 'nairobi'), 'offboarded', 'Proof of authority missing.',
        now() - interval '1 day', now() - interval '2 days'),
       ('a3480000-0000-4000-8000-0000000000e2', 'single_unit', '[Live host 348]', '+254700348001',
        (select id from public.city where slug = 'nairobi'), 'offboarded', 'Left NexG.',
        now() - interval '1 day', now() - interval '90 days');
update public.host set went_live_at = now() - interval '60 days'
 where id = 'a3480000-0000-4000-8000-0000000000e2';
insert into public.host_user (host_id, user_id, role) values
  ('a3480000-0000-4000-8000-0000000000e1', 'a3480000-0000-4000-8000-0000000000a4', 'owner'),
  ('a3480000-0000-4000-8000-0000000000e2', 'a3480000-0000-4000-8000-0000000000a5', 'owner');

select pg_temp.as_user('a3480000-0000-4000-8000-0000000000a3');
select throws_ok($$ select public.rpc_host_reapply('a3480000-0000-4000-8000-0000000000e1') $$,
  '42501', 'Only the account owner can apply again.', 'Someone else cannot reopen it.');

select pg_temp.as_user('a3480000-0000-4000-8000-0000000000a4');
select is(public.rpc_host_reapply('a3480000-0000-4000-8000-0000000000e1')::text, 'applied',
  'A declined host applies again and is back to documents needed.');
select ok((select submitted_at is null and status_reason is not null from public.host
            where id = 'a3480000-0000-4000-8000-0000000000e1'),
  'They see the earlier reason; submitting puts them in Pending again.');

select pg_temp.as_user('a3480000-0000-4000-8000-0000000000a5');
select throws_ok($$ select public.rpc_host_reapply('a3480000-0000-4000-8000-0000000000e2') $$,
  '22023', 'This account cannot apply again.', 'A host that was live and then offboarded cannot.');

select * from finish();
rollback;
