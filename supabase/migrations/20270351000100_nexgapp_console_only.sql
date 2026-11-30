-- nexgapp.com signs in to the NexG console only (owner's rule, 30 Nov 2026).
--
-- 20270350000100 kept nexgapp.com logins out of businesses. This extends it
-- to every partner and to new customer accounts:
--
-- 1. Supabase Auth (sign-up, Google/Apple sign-in, a user changing their
--    email) cannot create or move a login onto nexgapp.com unless it is a
--    staff login. Only writes made by the Auth service (session user
--    supabase_auth_admin) are checked: the console's staff invite
--    (rpc_staff_invite), migrations and seeds create staff logins directly in
--    the database and are admin actions.
-- 2. A nexgapp.com login cannot be added to a host or be a rider, and a host
--    cannot be given a nexgapp.com contact email.
--
-- Existing accounts are untouched by this file. The gated data fix that goes
-- with it moves the store-review and demo logins to nexg.test and unlinks the
-- other nexgapp.com logins from hosts and riders.

-- ------------------------------------------------------------ 1. the login

create or replace function public.tg_nexg_work_login_is_staff()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  /* session_user, not current_user: this function runs as its owner. */
  if session_user <> 'supabase_auth_admin' then
    return null;
  end if;
  if (authz.is_nexg_work_email(new.email) or authz.is_nexg_work_email(new.email_change))
     and not exists (select 1 from public.staff_user su
                      where su.user_id = new.id and su.status <> 'offboarded') then
    /* Only when it is new or the address changed: existing accounts are
       moved by the data fix, not locked by an unrelated update. */
    if tg_op = 'INSERT'
       or new.email is distinct from old.email
       or new.email_change is distinct from old.email_change then
      raise exception 'nexgapp.com emails are NexG staff logins and sign in to the console only.'
        using errcode = '42501';
    end if;
  end if;
  return null;
end;
$$;

revoke all on function public.tg_nexg_work_login_is_staff() from public, anon, authenticated;

drop trigger if exists nexg_work_login_is_staff on auth.users;
create trigger nexg_work_login_is_staff
  after insert or update of email, email_change on auth.users
  for each row execute function public.tg_nexg_work_login_is_staff();

-- ------------------------------------------------------------ 2. hosts and riders

create or replace function public.tg_partner_login_not_nexg_work()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.user_id is not null and exists (
       select 1 from auth.users u
        where u.id = new.user_id and authz.is_nexg_work_email(u.email)) then
    raise exception 'nexgapp.com emails are NexG staff logins and sign in to the console only.'
      using errcode = '42501';
  end if;
  return new;
end;
$$;

revoke all on function public.tg_partner_login_not_nexg_work() from public, anon, authenticated;

drop trigger if exists host_user_not_nexg_work on public.host_user;
create trigger host_user_not_nexg_work
  before insert or update of user_id on public.host_user
  for each row execute function public.tg_partner_login_not_nexg_work();

drop trigger if exists rider_not_nexg_work on public.rider;
create trigger rider_not_nexg_work
  before insert or update of user_id on public.rider
  for each row execute function public.tg_partner_login_not_nexg_work();

create or replace function public.tg_host_contact_not_nexg_work()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if authz.is_nexg_work_email(new.email)
     and (tg_op = 'INSERT' or new.email is distinct from old.email) then
    raise exception 'nexgapp.com emails are NexG staff logins. Use the host''s own email.'
      using errcode = '22023';
  end if;
  return new;
end;
$$;

revoke all on function public.tg_host_contact_not_nexg_work() from public, anon, authenticated;

drop trigger if exists host_contact_not_nexg_work on public.host;
create trigger host_contact_not_nexg_work
  before insert or update of email on public.host
  for each row execute function public.tg_host_contact_not_nexg_work();
