-- The merchant gets its signed documents by email, for safe keeping
-- (20270371000100): one email per signed document, documents signed together
-- in one email, an agreement the "business is live" email already carries
-- not sent twice, the business email first, Send again only when it did not
-- go, and the signing itself only marks it due.

begin;
create extension if not exists pgtap with schema extensions;
select plan(27);

create function pg_temp.as_user(p_sub text) returns void language sql as $f$
  select set_config('request.jwt.claims', json_build_object('sub', p_sub, 'role', 'authenticated')::text, true)
$f$;
create function pg_temp.emails(p_merchant text) returns integer language sql as $f$
  select count(*)::int from public.notification_outbox
  where template = 'partner_merchant_signed_documents' and payload ->> 'merchant_id' = p_merchant
$f$;
create function pg_temp.rows(p_merchant text) returns text language sql as $f$
  select string_agg(case when agreement_signed_id is not null then 'agreement' else 'dpa' end
                    || ':' || status, ',' order by agreement_signed_id is null)
  from public.merchant_signed_copy_email where merchant_id = p_merchant::uuid
$f$;
/* As if signed a minute ago, past the 20 seconds documents wait for each other. */
create function pg_temp.settle() returns void language sql as $f$
  update public.merchant_signed_copy_email set first_at = first_at - interval '1 minute'
  where status = 'pending'
$f$;

-- ------------------------------------------------------------------ fixtures

/* Only this test's documents are due. */
update public.merchant_signed_copy_email set status = 'skipped' where status = 'pending';

insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
select '00000000-0000-0000-0000-000000000000', u.id, 'authenticated', 'authenticated', u.email, '', now(), now(), now()
from (values
  ('5ced0000-0000-4000-8000-0000000000a1'::uuid, 'owner.kitchen99s@test.local'),
  ('5ced0000-0000-4000-8000-0000000000a2'::uuid, 'ops99s@test.local'),
  ('5ced0000-0000-4000-8000-0000000000a3'::uuid, 'stranger99s@test.local'),
  ('5ced0000-0000-4000-8000-0000000000a4'::uuid, 'owner.salon99s@test.local')
) as u (id, email);

insert into public.staff_user (id, user_id, email, display_name) values
  ('5ced0000-0000-4000-8000-0000000000b2', '5ced0000-0000-4000-8000-0000000000a2', 'ops99s@test.local', 'Ops 99s');
insert into public.role_grant (staff_user_id, role_id, city_id, granted_by, approved_by)
select '5ced0000-0000-4000-8000-0000000000b2', r.id, null,
       '00000000-0000-4000-8000-00000000000a', '00000000-0000-4000-8000-00000000000b'
from public.role r where r.key = 'merchant_ops';

insert into public.merchant_agreement_signer (id, signatory_name, signatory_title, representative_name,
  representative_title, po_box, registered_office, email, phone, website, in_room_commission_pct,
  signature_path, signature_type, signature_sha256)
values ('5ced0000-0000-4000-8000-0000000000e1', 'Amina CEO', 'Chief Executive', 'Brian Ops',
  'Head of Merchant Operations', '12345-00100', 'Example House, Nairobi', 'legal@nexg.test',
  '+254 700 000 000', 'www.nexg.test', 10, 'signer/5ced0000-0000-4000-8000-0000000000e1.png',
  'image/png', repeat('b', 64));

/* A live restaurant that applied through the form, a salon not live yet with
   only a business email on file, and a shop with no email at all. */
insert into public.merchant (id, legal_name, trading_name, category, contact_name, contact_phone,
  contact_email, city_id, status, went_live_at, explore_visible)
select x.id, x.legal, x.trading, x.category::public.merchant_category, x.contact, x.phone, x.email,
  (select id from public.city where slug = 'nairobi'), x.status::public.partner_status,
  case when x.status = 'live' then now() end, x.status = 'live'
from (values
  ('5ced0000-0000-4000-8000-0000000000c1'::uuid, 'Mama Kitchen Limited', 'Mama''s Kitchen',
   'restaurants_food', 'Achieng Owner', '+254712990001', 'old.kitchen99s@shop.example', 'live'),
  ('5ced0000-0000-4000-8000-0000000000c2'::uuid, 'Glow Salon Limited', 'Glow Salon',
   'beauty', 'Njeri Owner', '+254712990002', 'salon99s@shop.example', 'under_review'),
  ('5ced0000-0000-4000-8000-0000000000c3'::uuid, 'Duka Limited', 'Duka',
   'groceries_essentials', 'Kamau Owner', '+254712990003', null, 'under_review')
) as x (id, legal, trading, category, contact, phone, email, status);

insert into public.merchant_user (merchant_id, user_id, role) values
  ('5ced0000-0000-4000-8000-0000000000c1', '5ced0000-0000-4000-8000-0000000000a1', 'owner'),
  ('5ced0000-0000-4000-8000-0000000000c2', '5ced0000-0000-4000-8000-0000000000a4', 'owner');

set local session_replication_role = replica;
insert into public.merchant_application (merchant_id, revision, payload, review_state,
  submitted_revision, submitted_at, approved_revision, reviewed_at)
values ('5ced0000-0000-4000-8000-0000000000c1', 1,
  '{"categoryId": "restaurants_food", "subcategories": [], "business": {"name": "Mama''s Kitchen",
    "firstName": "Achieng", "lastName": "Owner", "phone": "+254712990001", "email": "kitchen99s@shop.example"}}',
  'approved', 1, now(), 1, now());
set local session_replication_role = origin;

insert into public.merchant_agreement_acceptance (id, merchant_id, category, agreement_id, version, accepted_by)
select x.id, x.merchant, x.category, a.id, a.version, null
from (values
  ('5ced0000-0000-4000-8000-0000000000d1'::uuid, '5ced0000-0000-4000-8000-0000000000c1'::uuid, 'restaurants_food'),
  ('5ced0000-0000-4000-8000-0000000000d2'::uuid, '5ced0000-0000-4000-8000-0000000000c2'::uuid, 'beauty'),
  ('5ced0000-0000-4000-8000-0000000000d3'::uuid, '5ced0000-0000-4000-8000-0000000000c3'::uuid, 'groceries_essentials')
) as x (id, merchant, category)
cross join lateral public.fn_merchant_agreement_for_category(x.category) a;

/* A signed agreement and a signed DPA, recorded as the console records them. */
create function pg_temp.sign_agreement(p_merchant text, p_reference text) returns void
language sql as $f$
  insert into public.merchant_agreement_signed (merchant_id, acceptance_id, agreement_id, version,
    signer_id, storage_path, sha256, bytes, pages, reference, template_version, effective_on, details)
  select x.merchant_id, x.id, x.agreement_id, x.version, '5ced0000-0000-4000-8000-0000000000e1',
    'signed/' || x.merchant_id || '/' || gen_random_uuid() || '.pdf', repeat('d', 64), 90000, 16,
    p_reference, '1+abc', current_date, '{}'
  from public.merchant_agreement_acceptance x where x.merchant_id = p_merchant::uuid
$f$;
create function pg_temp.sign_dpa(p_merchant text, p_reference text) returns void
language plpgsql as $f$
declare
  v_id uuid;
begin
  insert into public.merchant_dpa_acceptance (merchant_id, version, details, reference)
  values (p_merchant::uuid, (public.fn_merchant_dpa_current_version()).version, '{}', p_reference)
  returning id into v_id;
  update public.merchant_dpa_acceptance
     set storage_path = 'dpa/' || p_merchant || '/' || gen_random_uuid() || '.pdf',
         sha256 = repeat('e', 64), bytes = 70000, pages = 6, render_version = 'dpa-1',
         signer_id = '5ced0000-0000-4000-8000-0000000000e1', copy_stored_at = now()
   where id = v_id;
end;
$f$;

-- ------------------------------------------------------------------ wiring

select results_eq(
  $$select action collate "C", module, default_severity::text from audit.action_registry
    where action in ('merchant.signed_copies_emailed', 'merchant.signed_copies_resent') order by 1$$,
  $$values ('merchant.signed_copies_emailed' collate "C", 'merchants', 'info'),
           ('merchant.signed_copies_resent', 'merchants', 'notice')$$,
  'both actions are registered under Merchants');

select is(
  (select count(*)::int from public.fn_wiring_check()
    where finding ilike '%signed_cop%'),
  0,
  'the wiring check finds nothing wrong with the signed documents email');

select ok(
  (select relrowsecurity from pg_class where oid = 'public.merchant_signed_copy_email'::regclass)
    and not has_table_privilege('authenticated', 'public.merchant_signed_copy_email', 'select')
    and not has_table_privilege('anon', 'public.merchant_signed_copy_email', 'select'),
  'the record has row-level security and nobody signed in reads it directly');

select ok(
  not has_function_privilege('anon', 'public.rpc_merchant_signed_copy_email(uuid)', 'execute')
    and not has_function_privilege('anon', 'public.rpc_merchant_signed_copy_email_resend(uuid, text, text)', 'execute')
    and not has_function_privilege('authenticated', 'public.fn_merchant_signed_copies_queue(uuid[], uuid, text)', 'execute')
    and not has_function_privilege('authenticated', 'public.cron_merchant_signed_copy_emails()', 'execute')
    and not has_function_privilege('authenticated', 'public.fn_merchant_signed_copy_row(text, uuid)', 'execute'),
  'anon reaches neither RPC, and nobody signed in queues an email directly');

select ok(
  pg_get_functiondef('public.cron_minute_tick'::regproc)
    ~ 'cron_merchant_live_emails\(\).*cron_merchant_signed_copy_emails\(\)',
  'the minute tick queues them, after the live emails');

-- ---------------------------------------- a live business: agreement + DPA

select pg_temp.sign_agreement('5ced0000-0000-4000-8000-0000000000c1', 'NXG-MA-KITCHEN99S');
select pg_temp.sign_dpa('5ced0000-0000-4000-8000-0000000000c1', 'NXG-DPA-KITCHEN99S01');

select is(
  pg_temp.rows('5ced0000-0000-4000-8000-0000000000c1'),
  'agreement:pending,dpa:pending',
  'signing marks each document due, and nothing more');

select is(
  public.cron_merchant_signed_copy_emails(),
  '{"failed": 0}'::jsonb,
  'documents signed seconds ago wait, so ones signed together go together');

select pg_temp.settle();
select public.cron_merchant_live_emails();

select is(
  public.cron_merchant_signed_copy_emails(),
  '{"queued": 1, "failed": 0}'::jsonb,
  'the minute job queues one email for the business');

select is(
  pg_temp.rows('5ced0000-0000-4000-8000-0000000000c1'),
  'agreement:with_live_email,dpa:queued',
  'the agreement the live email carries is not sent twice; the DPA is queued');

select results_eq(
  $$select recipient, subject, status from public.notification_outbox
    where template = 'partner_merchant_signed_documents'
      and payload ->> 'merchant_id' = '5ced0000-0000-4000-8000-0000000000c1'$$,
  $$values ('kitchen99s@shop.example'::text, 'Your signed data processing agreement with NexG'::text, 'pending'::text)$$,
  'one email, to the business email the merchant gave');

select ok(
  (select jsonb_array_length(payload -> 'attachments') = 1
      and payload #>> '{attachments,0,bucket}' = 'merchant-agreements'
      and payload #>> '{attachments,0,path}' ~ '^dpa/5ced0000-0000-4000-8000-0000000000c1/'
      and payload #>> '{attachments,0,filename}' = 'NexG-data-processing-agreement-Mama-s-Kitchen-NXG-DPA-KITCHEN99S01.pdf'
      and payload #>> '{attachments,0,sha256}' = repeat('e', 64)
      and not (payload -> 'attachments' -> 0) ? 'kind'
   from public.notification_outbox
   where template = 'partner_merchant_signed_documents'
     and payload ->> 'merchant_id' = '5ced0000-0000-4000-8000-0000000000c1'),
  'it names the signed DPA to attach, its checksum and a readable file name');

select ok(
  (select body like 'Hi Achieng,%'
      and body like '%NexG has signed the data processing agreement that Mama''s Kitchen accepted.%'
      and body like '%reference NXG-DPA-KITCHEN99S01%'
      and payload #>> '{content,action,url}' = 'https://nexgapp.com/merchant/documents'
      and payload #> '{content,rows}' = '[["Data processing agreement", "NXG-DPA-KITCHEN99S01"]]'::jsonb
      and payload #>> '{content,callout,body}' like '%Business › Documents%'
   from public.notification_outbox
   where template = 'partner_merchant_signed_documents'
     and payload ->> 'merchant_id' = '5ced0000-0000-4000-8000-0000000000c1'),
  'the text greets the owner and names the document; the house design gets the same');

select is(
  (select count(*)::int from audit.audit_event
    where action = 'merchant.signed_copies_emailed' and actor_type = 'system'
      and target_id = '5ced0000-0000-4000-8000-0000000000c1'
      and after ->> 'status' = 'queued' and after ->> 'recipient' = 'business_email'),
  1,
  'queuing it is in the audit trail, without the address');

select public.cron_merchant_signed_copy_emails();
select is(pg_temp.emails('5ced0000-0000-4000-8000-0000000000c1'), 1,
  'the minute job never sends it twice');

-- ------------------------------- not live yet: both documents in one email

select pg_temp.sign_agreement('5ced0000-0000-4000-8000-0000000000c2', 'NXG-MA-SALON99S');
select pg_temp.sign_dpa('5ced0000-0000-4000-8000-0000000000c2', 'NXG-DPA-SALON99S0001');
select pg_temp.settle();
select public.cron_merchant_live_emails();
select public.cron_merchant_signed_copy_emails();

select ok(
  (select recipient = 'salon99s@shop.example'
      and subject = 'Your signed agreements with NexG'
      and jsonb_array_length(payload -> 'attachments') = 2
      and payload #>> '{attachments,0,path}' ~ '^signed/'
      and payload #>> '{attachments,1,path}' ~ '^dpa/'
      and body like '%signed the merchant agreement and data processing agreement that Glow Salon accepted.%'
   from public.notification_outbox
   where template = 'partner_merchant_signed_documents'
     and payload ->> 'merchant_id' = '5ced0000-0000-4000-8000-0000000000c2'),
  'a business not live yet gets both signed documents now, in one email, at its business email');

select is(
  (select count(distinct outbox_id)::int from public.merchant_signed_copy_email
    where merchant_id = '5ced0000-0000-4000-8000-0000000000c2' and status = 'queued'),
  1,
  'both documents point at that one email');

-- ---------------------------------------------------- nobody to send it to

select pg_temp.sign_agreement('5ced0000-0000-4000-8000-0000000000c3', 'NXG-MA-DUKA99S');
select pg_temp.settle();
select public.cron_merchant_signed_copy_emails();

select results_eq(
  $$select status, reason from public.merchant_signed_copy_email
    where merchant_id = '5ced0000-0000-4000-8000-0000000000c3'$$,
  $$values ('skipped'::text, 'The business has no email or owner account to send it to.'::text)$$,
  'a business with no email and no owner is skipped, and says why');

-- --------------------------------------------------------- for the console

set local role authenticated;
select pg_temp.as_user('5ced0000-0000-4000-8000-0000000000a3');

select throws_ok(
  $$select public.rpc_merchant_signed_copy_email('5ced0000-0000-4000-8000-0000000000c2')$$,
  '42501', 'Merchant staff only.',
  'someone who is not merchant staff cannot read it');

select pg_temp.as_user('5ced0000-0000-4000-8000-0000000000a2');

select is(
  (select jsonb_build_object(
     'agreement', s #>> '{agreement,state}', 'dpa', s #>> '{dpa,state}',
     'recipient', s #>> '{dpa,recipient}', 'source', s #>> '{dpa,recipient_source}',
     'can_resend', s #> '{dpa,can_resend}')
   from public.rpc_merchant_signed_copy_email('5ced0000-0000-4000-8000-0000000000c2') s),
  '{"agreement": "waiting", "dpa": "waiting", "recipient": "s•••@shop.example",
    "source": "business_email", "can_resend": false}'::jsonb,
  'staff see both waiting to go out, to a masked address');

select is(
  (select s #>> '{agreement,state}'
   from public.rpc_merchant_signed_copy_email('5ced0000-0000-4000-8000-0000000000c1') s),
  'with_live_email',
  'and see that the live business''s agreement went with the live email');

select throws_ok(
  $$select public.rpc_merchant_signed_copy_email_resend('5ced0000-0000-4000-8000-0000000000c2', 'dpa')$$,
  '55000', 'The email is still waiting to go out. Try again if it fails.',
  'Send again is refused while it is waiting');

reset role;
update public.notification_outbox set status = 'sent', sent_at = now()
where template = 'partner_merchant_signed_documents'
  and payload ->> 'merchant_id' = '5ced0000-0000-4000-8000-0000000000c2';
set local role authenticated;
select pg_temp.as_user('5ced0000-0000-4000-8000-0000000000a2');

select throws_like(
  $$select public.rpc_merchant_signed_copy_email_resend('5ced0000-0000-4000-8000-0000000000c2', 'agreement')$$,
  'The email was sent on %. One email goes out per signed document.',
  'and refused once it was sent');

reset role;
update public.notification_outbox set status = 'failed', sent_at = null, last_error = 'Resend 500'
where template = 'partner_merchant_signed_documents'
  and payload ->> 'merchant_id' = '5ced0000-0000-4000-8000-0000000000c2';
set local role authenticated;
select pg_temp.as_user('5ced0000-0000-4000-8000-0000000000a2');

select is(
  (select s #> '{dpa,can_resend}'
   from public.rpc_merchant_signed_copy_email('5ced0000-0000-4000-8000-0000000000c2') s),
  'true'::jsonb,
  'one that failed after its retries can be sent again');

select is(
  public.rpc_merchant_signed_copy_email_resend('5ced0000-0000-4000-8000-0000000000c2', 'dpa') ->> 'status',
  'queued',
  'Send again queues it');

reset role;

select ok(
  pg_temp.emails('5ced0000-0000-4000-8000-0000000000c2') = 2
    and (select jsonb_array_length(o.payload -> 'attachments')
         from public.notification_outbox o
         join public.merchant_signed_copy_email e on e.outbox_id = o.id
         where e.merchant_id = '5ced0000-0000-4000-8000-0000000000c2'
           and e.dpa_acceptance_id is not null) = 1
    and (select sends from public.merchant_signed_copy_email
         where merchant_id = '5ced0000-0000-4000-8000-0000000000c2' and dpa_acceptance_id is not null) = 2,
  'the new email carries that one document, and its row counts two sends');

select is(
  (select count(*)::int from audit.audit_event
    where action = 'merchant.signed_copies_resent' and actor_type = 'staff'
      and actor_id = '5ced0000-0000-4000-8000-0000000000b2'
      and target_id = '5ced0000-0000-4000-8000-0000000000c2'),
  1,
  'Send again records who asked');

set local role authenticated;
select pg_temp.as_user('5ced0000-0000-4000-8000-0000000000a2');
select throws_ok(
  $$select public.rpc_merchant_signed_copy_email_resend('5ced0000-0000-4000-8000-0000000000c3', 'dpa')$$,
  '55000', 'The data processing agreement is not signed yet. Issue the signed DPA first.',
  'Send again for a document not signed says so');
reset role;

select * from finish();
rollback;
