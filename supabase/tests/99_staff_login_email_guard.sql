-- nexgapp.com logins are for staff, and staff logins stay on nexgapp.com (20270350000100).

begin;
create extension if not exists pgtap with schema extensions;
select plan(14);

insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
select '00000000-0000-0000-0000-000000000000', u.id, 'authenticated', 'authenticated', u.email,
       extensions.crypt('Right-pass-350', extensions.gen_salt('bf')), now(), now(), now()
from (values
  ('a3500000-0000-4000-8000-0000000000a1'::uuid, 'staff350@nexgapp.com'),
  ('a3500000-0000-4000-8000-0000000000a2'::uuid, 'owner350@shop.example'),
  ('a3500000-0000-4000-8000-0000000000a3'::uuid, 'work350@nexgapp.com'),
  ('a3500000-0000-4000-8000-0000000000a4'::uuid, 'gmail350@gmail.com'),
  ('a3500000-0000-4000-8000-0000000000a5'::uuid, 'boss350@nexgapp.com')
) as u (id, email);

insert into public.staff_user (id, user_id, email, display_name) values
  ('a3500000-0000-4000-8000-0000000000b1', 'a3500000-0000-4000-8000-0000000000a1', 'staff350@nexgapp.com', 'Staff 350'),
  ('a3500000-0000-4000-8000-0000000000b5', 'a3500000-0000-4000-8000-0000000000a5', 'boss350@nexgapp.com', 'Boss 350');

-- ------------------------------------------------------------ the staff login

select throws_ok($$ update auth.users set email = 'merchant350@gmail.com'
                     where id = 'a3500000-0000-4000-8000-0000000000a1' $$,
  '42501', null, 'A staff login cannot be moved off nexgapp.com.');
select throws_ok($$ update auth.users set email_change = 'merchant350@gmail.com'
                     where id = 'a3500000-0000-4000-8000-0000000000a1' $$,
  '42501', null, 'Nor can a code be sent to move it.');
select lives_ok($$ update auth.users set email = 'staff350b@nexgapp.com'
                    where id = 'a3500000-0000-4000-8000-0000000000a1' $$,
  'It can move to another nexgapp.com address.');
select lives_ok($$ update auth.users set email = 'owner350b@gmail.com'
                    where id = 'a3500000-0000-4000-8000-0000000000a2' $$,
  'A customer or merchant login changes its email as before.');

update public.staff_user set status = 'offboarded' where id = 'a3500000-0000-4000-8000-0000000000b1';
select lives_ok($$ update auth.users set email = 'former350@gmail.com'
                    where id = 'a3500000-0000-4000-8000-0000000000a1' $$,
  'An offboarded staff member''s login is no longer held to it.');

-- ------------------------------------------------------------ the staff record

select throws_ok($$ insert into public.staff_user (user_id, email, display_name)
                    values ('a3500000-0000-4000-8000-0000000000a4', 'gmail350@nexgapp.com', 'X') $$,
  '22023', null, 'A staff record cannot be linked to a Gmail login.');
select throws_ok($$ insert into public.staff_user (user_id, email, display_name)
                    values (null, 'someone350@gmail.com', 'X') $$,
  '22023', null, 'Nor carry a Gmail address.');
select ok(authz.staff_email_allowed('ops@team.example.test') and authz.staff_email_allowed('qa@example.com'),
  'Reserved test domains, which receive no mail, are allowed.');

-- ------------------------------------------------------------ self-service change

select set_config('request.jwt.claims',
  '{"sub":"a3500000-0000-4000-8000-0000000000a5","role":"authenticated"}', true);
select throws_ok($$ select public.rpc_my_staff_email_change('boss350b@nexgapp.com', 'Right-pass-350') $$,
  '42501', 'Ask a super admin to change your sign-in email.',
  'Staff who are not super admins cannot change their own sign-in email.');

insert into public.role_grant (staff_user_id, role_id, city_id, granted_by, approved_by)
select 'a3500000-0000-4000-8000-0000000000b5', r.id, null,
       'a3500000-0000-4000-8000-0000000000b5',
       /* Where super admins exist (production), a new grant needs one of them to approve. */
       (select g.staff_user_id from public.role_grant g join public.role r2 on r2.id = g.role_id
         join public.staff_user su on su.id = g.staff_user_id
         where r2.key = 'super_admin' and g.revoked_at is null and su.status = 'active'
           and g.staff_user_id <> 'a3500000-0000-4000-8000-0000000000b5'
         limit 1)
from public.role r where r.key = 'super_admin';
select throws_ok($$ select public.rpc_my_staff_email_change('boss350@gmail.com', 'Right-pass-350') $$,
  '23514', 'Staff sign-in emails are nexgapp.com addresses.',
  'A super admin cannot move their own login off nexgapp.com either.');

-- ------------------------------------------------------------ never a merchant

reset role;
select set_config('request.jwt.claims', null, true);

insert into public.merchant (id, legal_name, trading_name, category, contact_name, contact_phone,
  contact_email, city_id, status)
values ('a3500000-0000-4000-8000-0000000000c1', 'Shop 350 Limited', 'Shop 350', 'beauty',
  'Owner 350', '+254712350001', 'shop350@shop.example',
  (select id from public.city where slug = 'nairobi'), 'applied');

select throws_ok($$ insert into public.merchant_user (merchant_id, user_id, role)
                    values ('a3500000-0000-4000-8000-0000000000c1', 'a3500000-0000-4000-8000-0000000000a3', 'owner') $$,
  '42501', null, 'A nexgapp.com login cannot be added to a business.');
select throws_ok($$ update public.merchant set contact_email = 'shop350@nexgapp.com'
                     where id = 'a3500000-0000-4000-8000-0000000000c1' $$,
  '22023', null, 'A business cannot be given a nexgapp.com contact email.');

insert into public.merchant_user (merchant_id, user_id, role)
values ('a3500000-0000-4000-8000-0000000000c1', 'a3500000-0000-4000-8000-0000000000a4', 'owner');
select throws_ok($$ update auth.users set email_change = 'gmail350@nexgapp.com'
                     where id = 'a3500000-0000-4000-8000-0000000000a4' $$,
  '42501', null, 'A business member cannot move their login onto nexgapp.com.');
select lives_ok($$ update auth.users set email = 'owner350c@shop.example'
                    where id = 'a3500000-0000-4000-8000-0000000000a4' $$,
  'They can still change to another address.');

select * from finish();
rollback;
