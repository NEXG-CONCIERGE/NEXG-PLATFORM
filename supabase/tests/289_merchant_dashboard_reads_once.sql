-- The set-up steps work out readiness once per merchant, and fn_partner_home
-- finds the account's business through its own memberships, with the same
-- answers as before (20270386000400).

begin;
create extension if not exists pgtap with schema extensions;
select plan(9);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, is_anonymous, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000','c2890000-0000-4000-8000-000000000001',
   'authenticated','authenticated','owner289@example.test',now(),false,now(),now()),
  ('00000000-0000-0000-0000-000000000000','c2890000-0000-4000-8000-000000000002',
   'authenticated','authenticated','host289@example.test',now(),false,now(),now()),
  ('00000000-0000-0000-0000-000000000000','c2890000-0000-4000-8000-000000000003',
   'authenticated','authenticated','nobody289@example.test',now(),false,now(),now()),
  ('00000000-0000-0000-0000-000000000000','c2890000-0000-4000-8000-000000000004',
   'authenticated','authenticated','gone289@example.test',now(),false,now(),now());

insert into public.merchant (id, legal_name, trading_name, category, contact_name,
                             contact_phone, contact_email, city_id, status,
                             explore_visible, accepting_orders, went_live_at,
                             deleted_at, deleted_until, deletion_state)
values
  ('c2891000-0000-4000-8000-00000000000a','[Legal 289a] Ltd','[Shop 289a]','restaurant',
   '[Contact]','+254700002891','shop289a@example.test',
   (select id from public.city where slug = 'nairobi'),'live', true, true, now() - interval '30 days',
   null, null, null),
  ('c2891000-0000-4000-8000-00000000000d','[Legal 289d] Ltd','[Shop 289d]','restaurant',
   '[Contact]','+254700002892','shop289d@example.test',
   (select id from public.city where slug = 'nairobi'),'under_review', false, false, null,
   null, null, null);
insert into public.merchant_user (merchant_id, user_id, role)
values ('c2891000-0000-4000-8000-00000000000a','c2890000-0000-4000-8000-000000000001','owner'),
       ('c2891000-0000-4000-8000-00000000000d','c2890000-0000-4000-8000-000000000004','owner');
-- Then deleted, with its restore window and saved state, as a business is:
-- members first, deletion after (a deleted business takes no new members).
update public.merchant
   set deleted_at = now(), deleted_until = now() + interval '30 days', deletion_state = '{}'::jsonb
 where id = 'c2891000-0000-4000-8000-00000000000d';

insert into public.host (id, kind, display_name, phone, city_id, status, verified_at, went_live_at)
values ('c2892000-0000-4000-8000-0000000000c0', 'multi_unit', '[Host 289]', '+254700289000',
        (select id from public.city where slug = 'nairobi'), 'live', now(), now());
insert into public.host_user (host_id, user_id, role)
values ('c2892000-0000-4000-8000-0000000000c0', 'c2890000-0000-4000-8000-000000000002', 'owner');

-- ---------------------------------------------------------- the set-up steps

select ok(
  pg_get_viewdef('public.merchant_setup_progress_v'::regclass) ~* 'offset 0',
  'Readiness is fenced, so it is worked out once per merchant.');

select results_eq(
  $$ select attname::text collate "default", format_type(atttypid, atttypmod)
       from pg_attribute
      where attrelid = 'public.merchant_setup_progress_v'::regclass and attnum > 0 and not attisdropped
      order by attnum $$,
  $$ values ('merchant_id', 'uuid'), ('trading_name', 'text'), ('status', 'text'),
            ('submitted_at', 'timestamp with time zone'), ('went_live_at', 'timestamp with time zone'),
            ('readiness', 'jsonb'), ('step_profile', 'boolean'), ('step_hours', 'boolean'),
            ('step_team', 'boolean'), ('step_catalogue', 'boolean'), ('step_documents', 'boolean'),
            ('step_payout', 'boolean'), ('step_live', 'boolean'), ('done_count', 'integer'),
            ('of_count', 'integer'), ('next_step', 'integer'), ('can_go_live', 'boolean'),
            ('is_live', 'boolean') $$,
  'The same columns, names, types and order.');

select is(
  (select readiness from public.merchant_setup_progress_v
    where merchant_id = 'c2891000-0000-4000-8000-00000000000a'),
  public.fn_merchant_readiness('c2891000-0000-4000-8000-00000000000a'),
  'The readiness shown is the function''s answer.');

select is(
  (select done_count = step_profile::int + step_hours::int + step_team::int + step_catalogue::int
                       + step_documents::int + step_payout::int + step_live::int
          and step_live and is_live
     from public.merchant_setup_progress_v
    where merchant_id = 'c2891000-0000-4000-8000-00000000000a'),
  true,
  'The steps add up, and a live merchant has its last step done.');

-- ---------------------------------------------- where a partner account belongs

select set_config('request.jwt.claims',
  '{"sub":"c2890000-0000-4000-8000-000000000001","role":"authenticated"}', true);
select is(
  (select row(j ->> 'kind', j ->> 'id', j ->> 'home')::text from public.fn_partner_home() j),
  '(merchant,c2891000-0000-4000-8000-00000000000a,/merchant)',
  'A member lands on their own business.');

select set_config('request.jwt.claims',
  '{"sub":"c2890000-0000-4000-8000-000000000004","role":"authenticated"}', true);
select is(
  public.fn_partner_home() ->> 'kind', 'guest',
  'A member of a deleted business only is not sent to it.');

select set_config('request.jwt.claims',
  '{"sub":"c2890000-0000-4000-8000-000000000002","role":"authenticated"}', true);
select is(
  (select row(j ->> 'kind', j ->> 'id')::text from public.fn_partner_home() j),
  '(host,c2892000-0000-4000-8000-0000000000c0)',
  'A host member lands on their host.');

select set_config('request.jwt.claims',
  '{"sub":"c2890000-0000-4000-8000-000000000003","role":"authenticated"}', true);
select is(
  public.fn_partner_home() ->> 'kind', 'guest',
  'An account with no business, rider or host is a guest.');

select ok(
  pg_get_functiondef('public.fn_partner_home()'::regprocedure) !~ 'is_merchant_member\(mm\.id\)'
  and pg_get_functiondef('public.fn_partner_home()'::regprocedure) !~ 'is_host_member\(hh\.id\)',
  'No membership helper is called once per business or host.');

select * from finish();
rollback;
