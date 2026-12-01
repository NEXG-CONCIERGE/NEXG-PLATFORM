-- Host dashboard: team invitations, team changes, editable priority rules and
-- the host's own signed-in devices.
--
-- The host workspace (/host) listed the team read-only ("Request an access
-- change" opened a support message), showed priority rules it could not
-- change, and its Devices list was one hard-coded "This session" row.
--
-- 1. host_invite + rpc_host_invite_member / rpc_host_invite_revoke: an owner
--    invites somebody by email as owner or manager, optionally limited to some
--    units. The email (outbox, the team-invitation design) says to sign in at
--    nexgapp.com/hosts/sign-in with that address.
-- 2. rpc_host_invites_accept(): turns every open invitation addressed to the
--    signed-in account's confirmed email into a host_user row, as
--    rpc_merchant_invites_accept does for merchants. The web app calls it when
--    somebody opens the host workspace. nexgapp.com logins are refused by the
--    invite and by the host_user_not_nexg_work trigger (20270351000100).
-- 3. rpc_host_team: members with email and name, plus open invitations.
-- 4. rpc_host_member_update / rpc_host_member_remove: an owner changes a
--    member's role and units or removes them; anyone may remove themselves.
--    A host always keeps at least one owner.
-- 5. rpc_host_priority_rules_set: an owner saves the reply time per priority.
-- 6. rpc_host_my_sessions(): the caller's own sign-ins (auth.sessions), for
--    the Devices list. Only the caller's own rows; no tokens.
--
-- Rollback:
--   drop function public.rpc_host_my_sessions();
--   drop function public.rpc_host_priority_rules_set(uuid, jsonb);
--   drop function public.rpc_host_member_remove(uuid, uuid);
--   drop function public.rpc_host_member_update(uuid, uuid, text, uuid[]);
--   drop function public.rpc_host_team(uuid);
--   drop function public.rpc_host_invites_accept();
--   drop function public.rpc_host_invite_revoke(uuid);
--   drop function public.rpc_host_invite_member(uuid, text, text, uuid[]);
--   drop function public.fn_host_units_checked(uuid, uuid[]);
--   drop function authz.is_host_owner(uuid);
--   drop table public.host_invite;
--   delete from audit.action_registry where action in ('host.member_invited',
--     'host.invite_revoked', 'host.member_joined', 'host.member_changed',
--     'host.member_removed', 'host.priority_rules_changed');

insert into audit.action_registry (action, module, default_severity, description) values
  ('host.member_invited', 'hotels', 'notice', 'A host owner invited somebody to the host team'),
  ('host.invite_revoked', 'hotels', 'info', 'A host owner withdrew a team invitation'),
  ('host.member_joined', 'hotels', 'notice',
   'Somebody accepted a host team invitation by signing in with the invited email address'),
  ('host.member_changed', 'hotels', 'notice', 'A host owner changed a member''s role or units'),
  ('host.member_removed', 'hotels', 'notice', 'Somebody was removed from, or left, a host team'),
  ('host.priority_rules_changed', 'hotels', 'info', 'A host owner changed the reply time per priority')
on conflict (action) do nothing;

-- ════════════════════════════════════════════════ invitations

create table if not exists public.host_invite (
  id uuid primary key default gen_random_uuid(),
  host_id uuid not null references public.host (id) on delete cascade,
  email text not null check (email = lower(email)),
  role text not null default 'manager' check (role in ('owner', 'manager')),
  /* Null: every unit of the host. */
  units uuid[],
  invited_by uuid references auth.users (id) on delete set null,
  accepted_at timestamptz,
  accepted_user_id uuid references auth.users (id) on delete set null,
  revoked_at timestamptz,
  created_at timestamptz not null default now()
);

create unique index if not exists host_invite_one_open
  on public.host_invite (host_id, email)
  where accepted_at is null and revoked_at is null;
create index if not exists host_invite_by_email
  on public.host_invite (email)
  where accepted_at is null and revoked_at is null;

/* Read and written only through the functions below. */
alter table public.host_invite enable row level security;
revoke all on table public.host_invite from anon, authenticated;

/* The caller owns this host (a manager is a member too). */
create or replace function authz.is_host_owner(p_host_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.host_user hu
    where hu.host_id = p_host_id
      and hu.user_id = (select auth.uid())
      and hu.role = 'owner'
  )
$$;

revoke all on function authz.is_host_owner(uuid) from public, anon;
grant execute on function authz.is_host_owner(uuid) to authenticated;

/* Units must belong to the host; an empty list means every unit (null). */
create or replace function public.fn_host_units_checked(p_host_id uuid, p_units uuid[])
returns uuid[]
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_units is null or cardinality(p_units) = 0 then
    return null;
  end if;
  if exists (
    select 1 from unnest(p_units) as x(id)
    where not exists (select 1 from public.unit u where u.id = x.id and u.host_id = p_host_id)
  ) then
    raise exception 'One of those units is not yours.' using errcode = '22023';
  end if;
  return (select array_agg(distinct x.id) from unnest(p_units) as x(id));
end;
$$;

revoke all on function public.fn_host_units_checked(uuid, uuid[]) from public, anon, authenticated;

create or replace function public.rpc_host_invite_member(
  p_host_id uuid,
  p_email text,
  p_role text default 'manager',
  p_units uuid[] default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_email text := lower(nullif(trim(p_email), ''));
  v_units uuid[];
  v_name text;
  v_invite_id uuid;
begin
  if not authz.is_host_owner(p_host_id) then
    raise exception 'Only an owner can change the team.' using errcode = '42501';
  end if;
  if v_email is null or v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    raise exception 'Invite by email address. They join by signing in to NexG with it.'
      using errcode = '22023';
  end if;
  if authz.is_nexg_work_email(v_email) then
    raise exception 'nexgapp.com emails are NexG staff logins. Use the person''s own email.'
      using errcode = '22023';
  end if;
  if p_role not in ('owner', 'manager') then
    raise exception 'Role must be owner or manager.' using errcode = '22023';
  end if;
  v_units := public.fn_host_units_checked(p_host_id, p_units);
  if p_role = 'owner' and v_units is not null then
    raise exception 'An owner sees every unit.' using errcode = '22023';
  end if;

  if exists (select 1 from public.host_user hu join auth.users u on u.id = hu.user_id
              where hu.host_id = p_host_id and lower(u.email) = v_email) then
    raise exception '% is already on the team.', v_email using errcode = '23505';
  end if;
  if exists (select 1 from public.host_invite
              where host_id = p_host_id and email = v_email
                and accepted_at is null and revoked_at is null) then
    raise exception 'There is already an open invitation to %.', v_email using errcode = '23505';
  end if;

  insert into public.host_invite (host_id, email, role, units, invited_by)
  values (p_host_id, v_email, p_role, v_units, (select auth.uid()))
  returning id into v_invite_id;

  select display_name into v_name from public.host where id = p_host_id;

  perform audit.log('host_user'::public.actor_type, 'hotels', 'host.member_invited',
    p_target_type => 'host', p_target_id => p_host_id,
    p_after => jsonb_build_object('role', p_role,
      'units', coalesce(cardinality(v_units), 0)));

  perform public.fn_notify_enqueue(
    p_channel => 'email',
    p_recipient => v_email,
    p_template => 'merchant_team_invite',
    p_subject => 'You have been added to ' || coalesce(v_name, 'a host') || ' on NexG',
    p_body => coalesce(v_name, 'A host') || ' has invited you to its NexG host team as '
      || case when p_role = 'owner' then 'an owner' else 'a manager' end
      || '. To accept, sign in at nexgapp.com/hosts/sign-in with this email address. '
      || 'No NexG account yet? Create one with this address first.',
    p_payload => jsonb_build_object('invite_id', v_invite_id, 'host_id', p_host_id),
    p_sensitive => false);

  return jsonb_build_object('ok', true, 'invite_id', v_invite_id);
end;
$$;

create or replace function public.rpc_host_invite_revoke(p_invite_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_invite public.host_invite;
begin
  select * into v_invite from public.host_invite where id = p_invite_id;
  if not found or not authz.is_host_owner(v_invite.host_id) then
    raise exception 'Only an owner can change the team.' using errcode = '42501';
  end if;
  if v_invite.accepted_at is not null or v_invite.revoked_at is not null then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  update public.host_invite set revoked_at = now() where id = p_invite_id;
  perform audit.log('host_user'::public.actor_type, 'hotels', 'host.invite_revoked',
    p_target_type => 'host', p_target_id => v_invite.host_id);
  return jsonb_build_object('ok', true, 'already', false);
end;
$$;

create or replace function public.rpc_host_invites_accept()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_email text;
  v_invite public.host_invite;
  v_joined int := 0;
begin
  if v_uid is null then
    return jsonb_build_object('ok', true, 'joined', 0);
  end if;
  /* Only a confirmed email proves the invited address. */
  select lower(u.email) into v_email from auth.users u
   where u.id = v_uid and u.email_confirmed_at is not null
     and coalesce(u.is_anonymous, false) = false;
  if v_email is null or authz.is_nexg_work_email(v_email) then
    return jsonb_build_object('ok', true, 'joined', 0);
  end if;

  for v_invite in
    select * from public.host_invite
     where email = v_email and accepted_at is null and revoked_at is null
     for update
  loop
    insert into public.host_user (host_id, user_id, role, units, invited_by, accepted_at)
    values (v_invite.host_id, v_uid, v_invite.role, v_invite.units, v_invite.invited_by, now())
    on conflict (host_id, user_id) do nothing;
    update public.host_invite
       set accepted_at = now(), accepted_user_id = v_uid
     where id = v_invite.id;
    perform audit.log('host_user'::public.actor_type, 'hotels', 'host.member_joined',
      p_target_type => 'host', p_target_id => v_invite.host_id,
      p_after => jsonb_build_object('role', v_invite.role));
    v_joined := v_joined + 1;
  end loop;

  return jsonb_build_object('ok', true, 'joined', v_joined);
end;
$$;

/* The Team list: members with their email and name, and open invitations.
   Any member may read it; a member limited to some units still sees who is on
   the team. */
create or replace function public.rpc_host_team(p_host_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not exists (select 1 from public.host_user
                  where host_id = p_host_id and user_id = (select auth.uid())) then
    raise exception 'Not your host.' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'members', coalesce((
      select jsonb_agg(jsonb_build_object(
               'user_id', hu.user_id, 'email', u.email,
               'name', coalesce(nullif(u.raw_user_meta_data ->> 'full_name', ''),
                                nullif(u.raw_user_meta_data ->> 'name', '')),
               'role', hu.role, 'units', to_jsonb(hu.units),
               'accepted_at', hu.accepted_at)
             order by hu.created_at)
        from public.host_user hu
        join auth.users u on u.id = hu.user_id
       where hu.host_id = p_host_id), '[]'::jsonb),
    'invites', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', i.id, 'email', i.email, 'role', i.role,
               'units', to_jsonb(i.units), 'created_at', i.created_at)
             order by i.created_at desc)
        from public.host_invite i
       where i.host_id = p_host_id
         and i.accepted_at is null and i.revoked_at is null), '[]'::jsonb));
end;
$$;

-- ════════════════════════════════════════════════ team changes

create or replace function public.rpc_host_member_update(
  p_host_id uuid,
  p_user_id uuid,
  p_role text,
  p_units uuid[] default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_units uuid[];
  v_old public.host_user;
begin
  if not authz.is_host_owner(p_host_id) then
    raise exception 'Only an owner can change the team.' using errcode = '42501';
  end if;
  if p_role not in ('owner', 'manager') then
    raise exception 'Role must be owner or manager.' using errcode = '22023';
  end if;
  v_units := public.fn_host_units_checked(p_host_id, p_units);
  if p_role = 'owner' then
    v_units := null;
  end if;

  select * into v_old from public.host_user
   where host_id = p_host_id and user_id = p_user_id for update;
  if not found then
    raise exception 'That person is not on the team.' using errcode = 'P0002';
  end if;
  if v_old.role = 'owner' and p_role <> 'owner'
     and not exists (select 1 from public.host_user
                      where host_id = p_host_id and role = 'owner' and user_id <> p_user_id) then
    raise exception 'A host needs at least one owner. Make somebody else an owner first.'
      using errcode = '23514';
  end if;

  update public.host_user set role = p_role, units = v_units
   where host_id = p_host_id and user_id = p_user_id;

  perform audit.log('host_user'::public.actor_type, 'hotels', 'host.member_changed',
    p_target_type => 'host', p_target_id => p_host_id,
    p_before => jsonb_build_object('role', v_old.role,
      'units', coalesce(cardinality(v_old.units), 0)),
    p_after => jsonb_build_object('role', p_role, 'units', coalesce(cardinality(v_units), 0)));
  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.rpc_host_member_remove(p_host_id uuid, p_user_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_old public.host_user;
begin
  if not (authz.is_host_owner(p_host_id) or p_user_id = (select auth.uid())) then
    raise exception 'Only an owner can change the team.' using errcode = '42501';
  end if;
  select * into v_old from public.host_user
   where host_id = p_host_id and user_id = p_user_id for update;
  if not found then
    raise exception 'That person is not on the team.' using errcode = 'P0002';
  end if;
  if v_old.role = 'owner'
     and not exists (select 1 from public.host_user
                      where host_id = p_host_id and role = 'owner' and user_id <> p_user_id) then
    raise exception 'A host needs at least one owner. Make somebody else an owner first.'
      using errcode = '23514';
  end if;

  delete from public.host_user where host_id = p_host_id and user_id = p_user_id;

  perform audit.log('host_user'::public.actor_type, 'hotels', 'host.member_removed',
    p_target_type => 'host', p_target_id => p_host_id,
    p_before => jsonb_build_object('role', v_old.role));
  return jsonb_build_object('ok', true);
end;
$$;

-- ════════════════════════════════════════════════ priority rules

/* p_rules: [{"priority":"high","minutes":15,"label":"Urgent"}, ...]. Every
   priority sent replaces its row; priorities not sent are left as they are. */
create or replace function public.rpc_host_priority_rules_set(p_host_id uuid, p_rules jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_rule jsonb;
  v_priority text;
  v_minutes int;
  v_label text;
begin
  if not authz.is_host_owner(p_host_id) then
    raise exception 'Only an owner can change priority rules.' using errcode = '42501';
  end if;
  if jsonb_typeof(p_rules) is distinct from 'array' then
    raise exception 'Send a list of rules.' using errcode = '22023';
  end if;

  for v_rule in select value from jsonb_array_elements(p_rules)
  loop
    v_priority := v_rule ->> 'priority';
    v_minutes := (v_rule ->> 'minutes')::int;
    v_label := nullif(trim(v_rule ->> 'label'), '');
    if v_priority is null or v_priority not in ('high', 'medium', 'low') then
      raise exception 'Priority must be high, medium or low.' using errcode = '22023';
    end if;
    if v_minutes is null or v_minutes < 1 or v_minutes > 10080 then
      raise exception 'Reply time must be between 1 minute and 7 days.' using errcode = '22023';
    end if;
    if v_label is null or length(v_label) > 60 then
      raise exception 'Each rule needs a name of up to 60 characters.' using errcode = '22023';
    end if;
    insert into public.host_priority_rule (host_id, priority, minutes, label)
    values (p_host_id, v_priority, v_minutes, v_label)
    on conflict (host_id, priority)
      do update set minutes = excluded.minutes, label = excluded.label;
  end loop;

  perform audit.log('host_user'::public.actor_type, 'hotels', 'host.priority_rules_changed',
    p_target_type => 'host', p_target_id => p_host_id, p_after => p_rules);
  return jsonb_build_object('ok', true);
end;
$$;

-- ════════════════════════════════════════════════ my devices

create or replace function public.rpc_host_my_sessions()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(to_jsonb(x) order by x.last_active_at desc), '[]'::jsonb)
  from (
    select s.id, s.created_at,
           coalesce(s.refreshed_at::timestamptz, s.updated_at, s.created_at) as last_active_at,
           s.user_agent, host(s.ip) as ip
      from auth.sessions s
     where s.user_id = (select auth.uid())
       and (s.not_after is null or s.not_after > now())
     order by 3 desc
     limit 20
  ) x
$$;

revoke all on function public.rpc_host_invite_member(uuid, text, text, uuid[]) from public, anon;
revoke all on function public.rpc_host_invite_revoke(uuid) from public, anon;
revoke all on function public.rpc_host_invites_accept() from public, anon;
revoke all on function public.rpc_host_team(uuid) from public, anon;
revoke all on function public.rpc_host_member_update(uuid, uuid, text, uuid[]) from public, anon;
revoke all on function public.rpc_host_member_remove(uuid, uuid) from public, anon;
revoke all on function public.rpc_host_priority_rules_set(uuid, jsonb) from public, anon;
revoke all on function public.rpc_host_my_sessions() from public, anon;
grant execute on function public.rpc_host_invite_member(uuid, text, text, uuid[]) to authenticated;
grant execute on function public.rpc_host_invite_revoke(uuid) to authenticated;
grant execute on function public.rpc_host_invites_accept() to authenticated;
grant execute on function public.rpc_host_team(uuid) to authenticated;
grant execute on function public.rpc_host_member_update(uuid, uuid, text, uuid[]) to authenticated;
grant execute on function public.rpc_host_member_remove(uuid, uuid) to authenticated;
grant execute on function public.rpc_host_priority_rules_set(uuid, jsonb) to authenticated;
grant execute on function public.rpc_host_my_sessions() to authenticated;
