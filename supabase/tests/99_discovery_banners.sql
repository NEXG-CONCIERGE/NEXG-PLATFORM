-- Discovery's banner cards, managed from the console (20270374000100).

begin;
create extension if not exists pgtap with schema extensions;
select plan(24);

insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
values ('00000000-0000-0000-0000-000000000000', 'a3700000-0000-4000-8000-0000000000a1', 'authenticated',
        'authenticated', 'growth370@nexgapp.com', '', now(), now(), now()),
       ('00000000-0000-0000-0000-000000000000', 'a3700000-0000-4000-8000-0000000000a2', 'authenticated',
        'authenticated', 'viewer370@nexgapp.com', '', now(), now(), now()),
       ('00000000-0000-0000-0000-000000000000', 'a3700000-0000-4000-8000-0000000000a3', 'authenticated',
        'authenticated', 'shopper370@example.com', '', now(), now(), now());

insert into public.staff_user (id, user_id, email, display_name) values
  ('a3700000-0000-4000-8000-0000000000b1', 'a3700000-0000-4000-8000-0000000000a1', 'growth370@nexgapp.com', 'Growth 370'),
  ('a3700000-0000-4000-8000-0000000000b2', 'a3700000-0000-4000-8000-0000000000a2', 'viewer370@nexgapp.com', 'Viewer 370');

insert into public.role_grant (staff_user_id, role_id, city_id, granted_by, approved_by)
select 'a3700000-0000-4000-8000-0000000000b1', r.id, null,
       'a3700000-0000-4000-8000-0000000000b2', 'a3700000-0000-4000-8000-0000000000b1'
  from public.role r where r.key = 'growth';
insert into public.role_grant (staff_user_id, role_id, city_id, granted_by, approved_by)
select 'a3700000-0000-4000-8000-0000000000b2', r.id, null,
       'a3700000-0000-4000-8000-0000000000b1', 'a3700000-0000-4000-8000-0000000000b2'
  from public.role r where r.key = 'read_only';

-- ------------------------------------------------------------ the seed

select is((select count(*)::int from public.discovery_banner where slug is not null), 10,
  'The ten cards Discovery showed are seeded.');
select is((select array_agg(slug order by sort) from public.discovery_banner where slug is not null),
  array['dinner-plans', 'everyday-finds', 'something-new', 'care-and-wellness', 'personal-style', 'city-mobility',
        'thoughtful-moments', 'more-time', 'take-the-scenic-route', 'local-experiences'],
  'In Discovery''s order.');

-- Two rows the public must not see.
insert into public.discovery_banner (id, title, description, action_label, accent, category_ids, builtin_image, sort, is_active, starts_at)
values ('a3700000-0000-4000-8000-0000000000c1', 'Off', 'Switched off', 'Go', '#ffb244', array['pets'], '02-groceries.webp', 200, false, null),
       ('a3700000-0000-4000-8000-0000000000c2', 'Later', 'Starts tomorrow', 'Go', '#ffb244', array['pets'], '02-groceries.webp', 210, true, now() + interval '1 day');

-- ------------------------------------------------------------ visitors

set local role anon;
select is((select count(*)::int from public.discovery_banner), 10, 'A visitor reads the live banners only.');
select throws_ok($$ insert into public.discovery_banner (title, description, action_label, accent, category_ids, builtin_image)
  values ('x', 'x', 'x', '#ffffff', array['pets'], '02-groceries.webp') $$, '42501', null, 'A visitor cannot add one.');
select throws_ok($$ select public.rpc_discovery_banner_set_active('a3700000-0000-4000-8000-0000000000c1', true) $$,
  '42501', null, 'Nor call the RPCs.');
reset role;

select set_config('request.jwt.claims', '{"sub":"a3700000-0000-4000-8000-0000000000a3","role":"authenticated"}', true);
set local role authenticated;
select is((select count(*)::int from public.discovery_banner), 10, 'A shopper reads the live banners only.');
select throws_ok($$ select public.rpc_discovery_banner_set_active('a3700000-0000-4000-8000-0000000000c1', true) $$,
  '42501', null, 'A shopper cannot switch one on.');
select throws_ok($$ update public.discovery_banner set title = 'x' $$, '42501', null, 'Nor write the table.');
reset role;

-- ------------------------------------------------------------ view-only staff

select set_config('request.jwt.claims', '{"sub":"a3700000-0000-4000-8000-0000000000a2","role":"authenticated"}', true);
set local role authenticated;
select is((select count(*)::int from public.discovery_banner), 12, 'View-only staff see every banner.');
select throws_ok($$ select public.rpc_discovery_banner_set_active('a3700000-0000-4000-8000-0000000000c1', true) $$,
  '42501', null, 'But cannot change one.');
reset role;

-- ------------------------------------------------------------ Growth (full access)

select set_config('request.jwt.claims', '{"sub":"a3700000-0000-4000-8000-0000000000a1","role":"authenticated"}', true);
set local role authenticated;

select ok(authz.can_edit_discovery_banners(), 'Growth may change banners.');

select throws_ok($$ select public.rpc_discovery_banner_save(null, '{"title":"New","description":"d","action_label":"Go",
  "accent":"#123456","category_ids":["pets"]}') $$, '22023', 'Upload a picture for the banner', 'A new banner needs a picture.');
select throws_ok($$ select public.rpc_discovery_banner_save(null, '{"title":"New","description":"d","action_label":"Go",
  "accent":"blue","category_ids":["pets"],"image_path":"0f8fad5b-d9cb-469f-a165-70867728950e.webp"}') $$,
  '22023', 'The accent colour must look like #ffb244', 'A colour must be a hex colour.');
select throws_ok($$ select public.rpc_discovery_banner_save(null, '{"title":"New","description":"d","action_label":"Go",
  "accent":"#123456","category_ids":[],"image_path":"0f8fad5b-d9cb-469f-a165-70867728950e.webp"}') $$,
  '22023', 'Choose at least one category', 'A banner needs a category.');
select throws_ok($$ select public.rpc_discovery_banner_save(null, '{"title":"New","description":"d","action_label":"Go",
  "accent":"#123456","category_ids":["pets"],"image_path":"0f8fad5b-d9cb-469f-a165-70867728950e.webp",
  "starts_at":"2027-01-02T00:00:00Z","ends_at":"2027-01-01T00:00:00Z"}') $$,
  '22023', 'The end date must be after the start date', 'It cannot end before it starts.');

select lives_ok($$ select public.rpc_discovery_banner_save(null, '{"title":" Holiday treats ","description":"Gifts for everyone.",
  "action_label":"Shop gifts","accent":"#FF91B1","category_ids":["flowers-gifts","experiences"],
  "image_path":"0f8fad5b-d9cb-469f-a165-70867728950e.webp","is_active":true}') $$, 'Growth adds a banner with a picture.');

reset role;
select results_eq($$ select title, accent, category_ids, sort, is_active, created_by from public.discovery_banner where title = 'Holiday treats' $$,
  $$ values ('Holiday treats'::text, '#ff91b1'::text, array['flowers-gifts','experiences']::text[], 220, true,
            'a3700000-0000-4000-8000-0000000000b1'::uuid) $$,
  'It is trimmed, its colour lower-cased, and it goes last.');
select is((select count(*)::int from audit.audit_event where action = 'discovery_banner.created'
            and target_label = 'Holiday treats'), 1, 'The audit log has it.');

set local role authenticated;
select lives_ok($$ select public.rpc_discovery_banner_save(
  (select id from public.discovery_banner where slug = 'city-mobility'),
  '{"title":"Your next trip, sorted","description":"New words.","action_label":"Plan your next trip",
    "accent":"#75d6e4","category_ids":["vehicle-rentals"],"is_active":true}') $$,
  'Editing a seeded banner without a new picture works.');
reset role;
select is((select builtin_image from public.discovery_banner where slug = 'city-mobility'), '06-mobility-transfers.webp',
  'It keeps its built-in picture.');

set local role authenticated;
select lives_ok($$ select public.rpc_discovery_banner_set_active('a3700000-0000-4000-8000-0000000000c1', true) $$,
  'Growth switches a banner on.');
select lives_ok($$ select public.rpc_discovery_banner_reorder(
  (select array_agg(id order by case when id = 'a3700000-0000-4000-8000-0000000000c1' then 0 else 1 end, sort)
     from public.discovery_banner)) $$, 'And moves it first.');
select throws_ok($$ select public.rpc_discovery_banner_reorder(array[(select id from public.discovery_banner limit 1)]) $$,
  '40001', null, 'An order that leaves banners out is refused.');
reset role;

set local role anon;
select is((select title from public.discovery_banner order by sort, created_at limit 1), 'Off',
  'Visitors now see it first.');
reset role;

select * from finish();
rollback;
