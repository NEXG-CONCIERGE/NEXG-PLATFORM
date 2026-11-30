-- nexgapp.com logins are for staff, and staff logins stay on nexgapp.com (2026-11-30).
--
-- On 30 Nov a staff member registered merchants while signed in with her
-- staff login, and the merchant form's email check moved that login (a
-- super_admin) onto a merchant's Gmail address. The database decides who is
-- staff by the login's id, not its email, so whoever controlled that Gmail
-- inbox was staff to the database. The form is fixed (main ce3577a7); this
-- makes the database refuse the same thing from any other path:
--
-- 1. A login linked to a staff record (not offboarded) can never be given, or
--    asked to verify, an email outside nexgapp.com, whoever asks: the user,
--    an admin API call, or a function. Reserved test domains that can receive
--    no mail (.test, .local, .example, .invalid, .localhost, example.com/org/net)
--    are allowed, so local and CI data keep working.
-- 2. A staff record can only be linked to such a login, and only carry such
--    an email.
-- 3. Changing your own staff sign-in email from the console is for super
--    admins only, and only to a nexgapp.com address.
-- 4. A nexgapp.com login is never a merchant (owner's rule, 30 Nov): it
--    cannot be added to a business, a business member cannot move their login
--    onto nexgapp.com, and a business cannot be given a nexgapp.com contact
--    email. Existing links are removed by a separate, gated data fix.

-- ------------------------------------------------------------ the rules

create or replace function authz.staff_email_allowed(p_email text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select coalesce(
    lower(trim(p_email)) ~ '^[^@\s]+@nexgapp\.com$'
    or lower(trim(p_email)) ~ '^[^@\s]+@([a-z0-9-]+\.)*[a-z0-9-]+\.(test|local|example|invalid|localhost)$'
    or lower(trim(p_email)) ~ '^[^@\s]+@example\.(com|org|net)$',
    false);
$$;

comment on function authz.staff_email_allowed(text) is
  'A staff login''s email: nexgapp.com, or a reserved test domain that cannot receive mail.';

create or replace function authz.is_nexg_work_email(p_email text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select coalesce(lower(trim(p_email)) ~ '@nexgapp\.com$', false);
$$;

comment on function authz.is_nexg_work_email(text) is
  'A nexgapp.com address: for the NexG console only, never a business.';

-- ------------------------------------------------------------ 1 + 4. the login

create or replace function public.tg_staff_login_email_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  /* 4. A business member never moves onto a NexG work email. */
  if exists (select 1 from public.merchant_user mu where mu.user_id = new.id)
     and ((new.email is distinct from old.email and authz.is_nexg_work_email(new.email))
          or (coalesce(new.email_change, '') <> '' and new.email_change is distinct from old.email_change
              and authz.is_nexg_work_email(new.email_change))) then
    raise exception 'A nexgapp.com email is for the NexG console only, not for a business.'
      using errcode = '42501';
  end if;

  /* 1. A staff login keeps its work email. */
  if not exists (select 1 from public.staff_user su
                  where su.user_id = new.id and su.status <> 'offboarded') then
    return new;
  end if;
  if new.email is distinct from old.email and not authz.staff_email_allowed(new.email) then
    raise exception 'A NexG staff login keeps its nexgapp.com email. A super admin changes staff emails.'
      using errcode = '42501';
  end if;
  if coalesce(new.email_change, '') <> '' and new.email_change is distinct from old.email_change
     and not authz.staff_email_allowed(new.email_change) then
    raise exception 'A NexG staff login keeps its nexgapp.com email. A super admin changes staff emails.'
      using errcode = '42501';
  end if;
  return new;
end;
$$;

revoke all on function public.tg_staff_login_email_guard() from public, anon, authenticated;

drop trigger if exists staff_login_email_guard on auth.users;
create trigger staff_login_email_guard
  before update of email, email_change on auth.users
  for each row execute function public.tg_staff_login_email_guard();

-- ------------------------------------------------------------ 2. the staff record

create or replace function public.tg_staff_user_email_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_login text;
begin
  if new.status = 'offboarded' then
    return new;
  end if;
  if new.email is not null and not authz.staff_email_allowed(new.email) then
    raise exception 'Staff use their nexgapp.com email.' using errcode = '22023';
  end if;
  if new.user_id is not null then
    select u.email into v_login from auth.users u where u.id = new.user_id;
    if v_login is not null and not authz.staff_email_allowed(v_login) then
      raise exception 'Staff sign in with their nexgapp.com email; that login uses another address.'
        using errcode = '22023';
    end if;
  end if;
  return new;
end;
$$;

revoke all on function public.tg_staff_user_email_guard() from public, anon, authenticated;

/* Only when a login is linked or the email is set: suspending or restoring a
   record whose login is being repaired must still work. */
drop trigger if exists staff_user_email_guard on public.staff_user;
create trigger staff_user_email_guard
  before insert or update of user_id, email on public.staff_user
  for each row execute function public.tg_staff_user_email_guard();

-- ------------------------------------------------------------ 3. self-service change

create or replace function public.rpc_my_staff_email_change(p_new_email text, p_current_password text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me uuid := authz.staff_id();
  v_user uuid := (select auth.uid());
  v_new text := lower(trim(p_new_email));
  v_old text;
begin
  if v_me is null then
    raise exception 'Sign in as staff first.' using errcode = 'insufficient_privilege';
  end if;
  if not authz.is_super_admin() then
    raise exception 'Ask a super admin to change your sign-in email.' using errcode = 'insufficient_privilege';
  end if;
  if v_new !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'That is not an email address.' using errcode = 'check_violation';
  end if;
  if not authz.staff_email_allowed(v_new) then
    raise exception 'Staff sign-in emails are nexgapp.com addresses.' using errcode = 'check_violation';
  end if;

  select email into v_old from public.staff_user where id = v_me;
  if v_old = v_new then
    raise exception 'That is already your email.' using errcode = 'check_violation';
  end if;

  if not exists (
    select 1 from auth.users u
     where u.id = v_user
       and u.encrypted_password = extensions.crypt(p_current_password, u.encrypted_password)
  ) then
    raise exception 'Your current password is not right.' using errcode = 'insufficient_privilege';
  end if;

  if exists (select 1 from public.staff_user where email = v_new)
     or exists (select 1 from auth.users where lower(email) = v_new) then
    raise exception 'Another account already uses that email.' using errcode = 'unique_violation';
  end if;

  update auth.users
     set email = v_new, email_confirmed_at = coalesce(email_confirmed_at, now()), updated_at = now()
   where id = v_user;

  update auth.identities
     set identity_data = identity_data || jsonb_build_object('email', v_new), updated_at = now()
   where user_id = v_user and provider = 'email';

  update public.staff_user set email = v_new where id = v_me;

  perform audit.log(
    p_actor_type => 'staff'::public.actor_type, p_module => 'staff',
    p_action => 'staff.email_changed', p_actor_id => v_me,
    p_target_type => 'staff_user', p_target_id => v_me,
    p_before => jsonb_build_object('email', v_old),
    p_after => jsonb_build_object('email', v_new),
    p_severity => 'high'::public.audit_severity);

  return jsonb_build_object('email', v_new);
end;
$$;

-- ------------------------------------------------------------ 4. never a merchant

create or replace function public.tg_merchant_user_not_nexg_work()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if exists (select 1 from auth.users u
              where u.id = new.user_id and authz.is_nexg_work_email(u.email)) then
    raise exception 'A nexgapp.com email is for the NexG console only. Register the business with the owner''s own email.'
      using errcode = '42501';
  end if;
  return new;
end;
$$;

revoke all on function public.tg_merchant_user_not_nexg_work() from public, anon, authenticated;

drop trigger if exists merchant_user_not_nexg_work on public.merchant_user;
create trigger merchant_user_not_nexg_work
  before insert or update of user_id on public.merchant_user
  for each row execute function public.tg_merchant_user_not_nexg_work();

create or replace function public.tg_merchant_contact_not_nexg_work()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if authz.is_nexg_work_email(new.contact_email)
     and (tg_op = 'INSERT' or new.contact_email is distinct from old.contact_email) then
    raise exception 'A nexgapp.com email is for the NexG console only. Use the business''s own email.'
      using errcode = '22023';
  end if;
  return new;
end;
$$;

revoke all on function public.tg_merchant_contact_not_nexg_work() from public, anon, authenticated;

drop trigger if exists merchant_contact_not_nexg_work on public.merchant;
create trigger merchant_contact_not_nexg_work
  before insert or update of contact_email on public.merchant
  for each row execute function public.tg_merchant_contact_not_nexg_work();
