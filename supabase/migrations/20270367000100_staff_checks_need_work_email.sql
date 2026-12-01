-- Staff rights follow the login's email as well as its id (2026-12-01).
--
-- On 30 Nov the merchant form moved a super_admin login onto a merchant's
-- Gmail address. The database decided who is staff by the login's id alone,
-- so whoever held that inbox was staff to the database. 20270350000100 stops
-- the email moving (triggers on auth.users and staff_user). This is the second
-- lock: even if a staff login's email were changed some other way (a trigger
-- disabled for maintenance, a direct edit), the three central staff checks
-- stop recognising it until its email is a staff email again.
--
-- A staff email is the one 20270350000100 allows: nexgapp.com, or a reserved
-- test domain that receives no mail (.test, .local, example.com), so local and
-- CI data keep working. A login with no email is judged as that migration
-- judges it (allowed); production has none.
--
-- authz.staff_id(), authz.has_role() (and so authz.is_super_admin()) and
-- authz.reaches_module() are what row security and the console use. Bodies are
-- unchanged apart from the added login check; the lookup is by primary key.

create or replace function authz.staff_login_on_work_email(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from auth.users u
     where u.id = p_user_id
       and (coalesce(u.email, '') = '' or authz.staff_email_allowed(u.email))
  );
$$;

comment on function authz.staff_login_on_work_email(uuid) is
  'True when the login exists and its email is a staff email (nexgapp.com or a reserved test domain).';

revoke all on function authz.staff_login_on_work_email(uuid) from public, anon;
grant execute on function authz.staff_login_on_work_email(uuid) to authenticated, service_role;

create or replace function authz.staff_id()
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select su.id
  from public.staff_user su
  where su.user_id = (select auth.uid())
    and su.status = 'active'
    and authz.staff_login_on_work_email(su.user_id)
$$;

create or replace function authz.has_role(p_role text, p_city uuid default null)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.role_grant rg
    join public.role r on r.id = rg.role_id
    join public.staff_user su on su.id = rg.staff_user_id
    where su.user_id = (select auth.uid())
      and su.status = 'active'
      and r.key = p_role
      and rg.revoked_at is null
      and (rg.expires_at is null or rg.expires_at > now())
      -- A null city_id on the grant means every city.
      and (rg.city_id is null or p_city is null or rg.city_id = p_city)
      and authz.staff_login_on_work_email(su.user_id)
  )
$$;

create or replace function authz.reaches_module(p_module text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.role_grant rg
    join public.role r on r.id = rg.role_id
    join public.staff_user su on su.id = rg.staff_user_id
    join public.role_module_access a on a.role_key = r.key
    where su.user_id = (select auth.uid())
      and su.status = 'active'
      and rg.revoked_at is null
      and (rg.expires_at is null or rg.expires_at > now())
      and a.module_key = p_module
      and a.level <> 'none'
      and authz.staff_login_on_work_email(su.user_id)
  )
$$;
