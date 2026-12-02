-- A live business's short description (20270372000100): only its owner or a
-- manager can set it, it is trimmed and kept to 160 characters, and guests
-- read it on merchant_public.

begin;
create extension if not exists pgtap with schema extensions;
select plan(10);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, is_anonymous, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000','c9720000-0000-4000-8000-000000000001',
   'authenticated','authenticated','owner972@example.test',now(),false,now(),now()),
  ('00000000-0000-0000-0000-000000000000','c9720000-0000-4000-8000-000000000002',
   'authenticated','authenticated','cashier972@example.test',now(),false,now(),now()),
  ('00000000-0000-0000-0000-000000000000','c9720000-0000-4000-8000-000000000003',
   'authenticated','authenticated','manager972@example.test',now(),false,now(),now());

insert into public.merchant (id, legal_name, trading_name, category, contact_name,
                             contact_phone, contact_email, city_id, status,
                             explore_visible, accepting_orders, went_live_at)
values
  ('c9721000-0000-4000-8000-00000000000a','[Legal 972a] Ltd','[Shop 972a]','restaurant',
   '[Contact]','+254700009721','shop972a@example.test',
   (select id from public.city where slug = 'nairobi'),'live', true, true, now() - interval '60 days'),
  ('c9721000-0000-4000-8000-00000000000b','[Legal 972b] Ltd','[Shop 972b]','restaurant',
   '[Contact]','+254700009722','shop972b@example.test',
   (select id from public.city where slug = 'nairobi'),'live', true, true, now() - interval '60 days');
insert into public.merchant_user (merchant_id, user_id, role)
values ('c9721000-0000-4000-8000-00000000000a','c9720000-0000-4000-8000-000000000001','owner'),
       ('c9721000-0000-4000-8000-00000000000a','c9720000-0000-4000-8000-000000000002','cashier'),
       ('c9721000-0000-4000-8000-00000000000a','c9720000-0000-4000-8000-000000000003','manager');
insert into public.merchant_branch (merchant_id, name, address_text, is_primary)
values ('c9721000-0000-4000-8000-00000000000a','Main','[Address]', true),
       ('c9721000-0000-4000-8000-00000000000b','Main','[Address]', true);

select has_column('public', 'merchant_public', 'short_description',
  'merchant_public shows the short description.');

set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"c9720000-0000-4000-8000-000000000001","role":"authenticated"}', true);

select is(
  public.rpc_merchant_set_short_description('c9721000-0000-4000-8000-00000000000a',
    '  Same-day dry cleaning in Kilimani.  '),
  'Same-day dry cleaning in Kilimani.',
  'The owner can save it, and surrounding spaces are trimmed.');

select throws_ok(
  $$select public.rpc_merchant_set_short_description('c9721000-0000-4000-8000-00000000000a', repeat('a', 161))$$,
  '22023', null, 'More than 160 characters is refused.');

select is(
  public.rpc_merchant_set_short_description('c9721000-0000-4000-8000-00000000000a', repeat('b', 160)),
  repeat('b', 160), 'Exactly 160 characters is kept.');

select throws_ok(
  $$select public.rpc_merchant_set_short_description('c9721000-0000-4000-8000-00000000000b', 'Not mine')$$,
  '42501', null, 'Not on another business.');

select set_config('request.jwt.claims',
  '{"sub":"c9720000-0000-4000-8000-000000000002","role":"authenticated"}', true);
select throws_ok(
  $$select public.rpc_merchant_set_short_description('c9721000-0000-4000-8000-00000000000a', 'Cashier')$$,
  '42501', null, 'Not by a cashier.');

select set_config('request.jwt.claims',
  '{"sub":"c9720000-0000-4000-8000-000000000003","role":"authenticated"}', true);
select is(
  public.rpc_merchant_set_short_description('c9721000-0000-4000-8000-00000000000a',
    'Wash, dry, fold and press.'),
  'Wash, dry, fold and press.', 'A manager can save it.');

set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);
select is(
  (select short_description from public.merchant_public
    where id = 'c9721000-0000-4000-8000-00000000000a'),
  'Wash, dry, fold and press.', 'A guest reads it on merchant_public.');

select throws_ok(
  $$select public.rpc_merchant_set_short_description('c9721000-0000-4000-8000-00000000000a', 'Guest')$$,
  '42501', null, 'Not by a guest.');

reset role;
select set_config('request.jwt.claims',
  '{"sub":"c9720000-0000-4000-8000-000000000001","role":"authenticated"}', true);
set local role authenticated;
select is(
  public.rpc_merchant_set_short_description('c9721000-0000-4000-8000-00000000000a', '   '),
  null, 'Empty text clears it.');

select * from finish();
rollback;
