-- nexgapp.com signs in to the NexG console only (20270351000100).

begin;
create extension if not exists pgtap with schema extensions;
select plan(6);

insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', 'a3510000-0000-4000-8000-0000000000a1', 'authenticated',
   'authenticated', 'work351@nexgapp.com', '', now(), now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'a3510000-0000-4000-8000-0000000000a2', 'authenticated',
   'authenticated', 'host351@example.test', '', now(), now(), now());

insert into public.host (id, kind, display_name, phone, city_id, status, email)
values ('a3510000-0000-4000-8000-0000000000e1', 'single_unit', '[Host 351]', '+254700351000',
        (select id from public.city where slug = 'nairobi'), 'applied', 'host351@example.test');

select throws_ok($$ insert into public.host_user (host_id, user_id, role)
                    values ('a3510000-0000-4000-8000-0000000000e1', 'a3510000-0000-4000-8000-0000000000a1', 'owner') $$,
  '42501', null, 'A nexgapp.com login cannot be added to a host.');
select lives_ok($$ insert into public.host_user (host_id, user_id, role)
                   values ('a3510000-0000-4000-8000-0000000000e1', 'a3510000-0000-4000-8000-0000000000a2', 'owner') $$,
  'Any other login can, as before.');
select throws_ok($$ update public.host set email = 'host351@nexgapp.com'
                     where id = 'a3510000-0000-4000-8000-0000000000e1' $$,
  '22023', null, 'A host cannot be given a nexgapp.com contact email.');

select throws_ok($$ insert into public.rider (first_name, last_name, phone, city_id, vehicle, plate_no, user_id)
                    values ('Work', 'Rider', '+254700351001', (select id from public.city where slug = 'nairobi'),
                            'motorbike', 'KMA 351A', 'a3510000-0000-4000-8000-0000000000a1') $$,
  '42501', null, 'A nexgapp.com login cannot be a rider.');

select ok(authz.is_nexg_work_email('Someone@NexgApp.com ') and not authz.is_nexg_work_email('a@nexgapp.co'),
  'Only nexgapp.com counts as a work email.');

/* Seeds and migrations (session user postgres) are not checked; Supabase
   Auth's own writes are, which pgTAP cannot run as. */
select lives_ok($$ update auth.users set email = 'other351@nexgapp.com'
                    where id = 'a3510000-0000-4000-8000-0000000000a2' $$,
  'A direct database change by an admin is not blocked by the Auth check.');

select * from finish();
rollback;
