-- Staff rights follow the login's email as well as its id (20270367000200).

begin;
create extension if not exists pgtap with schema extensions;
select plan(10);

insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
values ('00000000-0000-0000-0000-000000000000', 'a3670000-0000-4000-8000-0000000000a1', 'authenticated',
        'authenticated', 'boss367@nexgapp.com', '', now(), now(), now()),
       ('00000000-0000-0000-0000-000000000000', 'a3670000-0000-4000-8000-0000000000a2', 'authenticated',
        'authenticated', 'lead367@nexgapp.com', '', now(), now(), now());

insert into public.staff_user (id, user_id, email, display_name) values
  ('a3670000-0000-4000-8000-0000000000b1', 'a3670000-0000-4000-8000-0000000000a1', 'boss367@nexgapp.com', 'Boss 367'),
  ('a3670000-0000-4000-8000-0000000000b2', 'a3670000-0000-4000-8000-0000000000a2', 'lead367@nexgapp.com', 'Lead 367');

insert into public.role_grant (staff_user_id, role_id, city_id, granted_by, approved_by)
select 'a3670000-0000-4000-8000-0000000000b1', r.id, null,
       'a3670000-0000-4000-8000-0000000000b2', 'a3670000-0000-4000-8000-0000000000b1'
  from public.role r where r.key = 'finance';

select set_config('request.jwt.claims',
  '{"sub":"a3670000-0000-4000-8000-0000000000a1","role":"authenticated"}', true);

-- ------------------------------------------------------------ on the work email

select is(authz.staff_id(), 'a3670000-0000-4000-8000-0000000000b1'::uuid,
  'A staff login on its nexgapp.com email is staff.');
select ok(authz.has_role('finance'), 'Its roles count.');
select ok(authz.reaches_module('finance'), 'Its modules open.');

-- ------------------------------------------------------------ email moved by another path

-- Simulate the email being moved past the 20270350000100 triggers.
set local session_replication_role = replica;
update auth.users set email = 'taken367@gmail.com' where id = 'a3670000-0000-4000-8000-0000000000a1';
set local session_replication_role = origin;

select is(authz.staff_id(), null, 'Once the login is on a Gmail address it is not staff.');
select ok(not authz.has_role('finance'), 'Its roles no longer count.');
select ok(not authz.has_role('finance', null), 'Not in any city.');
select ok(not authz.reaches_module('finance'), 'Its modules close.');

-- ------------------------------------------------------------ back on the work email

set local session_replication_role = replica;
update auth.users set email = 'boss367@nexgapp.com' where id = 'a3670000-0000-4000-8000-0000000000a1';
set local session_replication_role = origin;

select is(authz.staff_id(), 'a3670000-0000-4000-8000-0000000000b1'::uuid,
  'Restoring the work email restores staff.');

-- ------------------------------------------------------------ test domains

set local session_replication_role = replica;
update auth.users set email = 'boss367@ops.test' where id = 'a3670000-0000-4000-8000-0000000000a1';
set local session_replication_role = origin;

select ok(authz.has_role('finance'), 'A reserved test domain still counts, for local and CI data.');

select set_config('request.jwt.claims', null, true);
select is(authz.staff_id(), null, 'Nobody signed in is nobody.');

select * from finish();
rollback;
