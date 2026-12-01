-- The console's set-up in one call (20270366000200): the same answer the five
-- separate reads gave, under the caller's own row security.

begin;
create extension if not exists pgtap with schema extensions;
select plan(8);

insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', 'a2730000-0000-4000-8000-000000000001',
   'authenticated', 'authenticated', 'ops.273@nexgapp.com', '', now(), now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'a2730000-0000-4000-8000-000000000002',
   'authenticated', 'authenticated', 'customer.273@example.com', '', now(), now(), now());

insert into public.staff_user (id, user_id, email, display_name)
values ('a2730000-0000-4000-8000-0000000000a1', 'a2730000-0000-4000-8000-000000000001',
        'ops.273@nexgapp.com', 'Ops 273');

insert into public.role_grant (staff_user_id, role_id, city_id, granted_by)
select 'a2730000-0000-4000-8000-0000000000a1',
       (select id from public.role where key = 'rider_ops'),
       (select id from public.city where slug = 'nairobi'),
       'a2730000-0000-4000-8000-0000000000a1';

-- ------------------------------------------------------------ staff member

set local request.jwt.claims = '{"sub":"a2730000-0000-4000-8000-000000000001","role":"authenticated"}';
set local role authenticated;

select is(public.rpc_my_staff_session() -> 'staff' ->> 'id', 'a2730000-0000-4000-8000-0000000000a1',
  'It returns the signed-in staff member.');

select is(public.rpc_my_staff_session() -> 'grants' -> 0 -> 'role' ->> 'key', 'rider_ops',
  'with their grant and its role,');

select is(jsonb_array_length(public.rpc_my_staff_session() -> 'grants'), 1,
  'and only their own grants.');

select is(jsonb_array_length(public.rpc_my_staff_session() -> 'modules'),
  (select count(*)::int from public.console_module),
  'It lists every module the staff member could read on its own.');

select is(jsonb_array_length(public.rpc_my_staff_session() -> 'access'),
  (select count(*)::int from public.role_module_access),
  'It returns the access matrix the staff member could read on its own.');

select ok(
  public.rpc_my_staff_session(true) -> 'modules' = 'null'::jsonb
  and not exists (
    select 1 from jsonb_array_elements(public.rpc_my_staff_session(true) -> 'access') a
     where a ->> 'module_key' <> 'finance'),
  'Accounting asks only for the finance rows.');

-- ------------------------------------------------------- not staff, signed out

set local request.jwt.claims = '{"sub":"a2730000-0000-4000-8000-000000000002","role":"authenticated"}';

select ok(
  public.rpc_my_staff_session() -> 'staff' = 'null'::jsonb
  and public.rpc_my_staff_session() -> 'grants' = '[]'::jsonb,
  'Someone who is not staff gets no staff row and no grants.');

reset role;

select ok(not has_function_privilege('anon', 'public.rpc_my_staff_session(boolean)', 'execute'),
  'Signed-out visitors cannot call it.');

select * from finish();
rollback;
