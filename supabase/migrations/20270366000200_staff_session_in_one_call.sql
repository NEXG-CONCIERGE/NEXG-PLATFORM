-- The console's page set-up in one call (owner's ask, 30 Nov 2026: "lightning
-- fast portals and admin").
--
-- Every console page opens with loadStaffSession (apps/admin/lib/staff.ts),
-- which made six API requests side by side: the sign-in check, staff_user,
-- role_grant, rpc_my_staff_profile, console_module and role_module_access.
-- The page waited for the slowest of the six, and each one paid for its own
-- request, token check and transaction. On 30 Nov 2026 the console made about
-- 3,400 of these set-ups a day, and in the busy afternoon each read took about
-- a second.
--
-- rpc_my_staff_session returns the same five reads in one answer. It runs as
-- the caller (security invoker), so row security decides what it sees exactly
-- as it did for the separate reads: the signed-in person's own staff row and
-- grants, and the module list and access matrix staff may read. The sign-in
-- check stays a separate call to the sign-in service, side by side with this.

create or replace function public.rpc_my_staff_session(p_accounting_only boolean default false)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
  with me as (
    select s.id, s.display_name, s.email, s.status, s.avatar_path
      from public.staff_user s
     where s.user_id = (select auth.uid())
  )
  select jsonb_build_object(
    'staff',
      (select jsonb_build_object('id', me.id, 'display_name', me.display_name,
                                 'email', me.email, 'status', me.status)
         from me),
    'avatar_path',
      case when p_accounting_only then null else (select me.avatar_path from me) end,
    'grants',
      coalesce((
        select jsonb_agg(jsonb_build_object(
                 'city_id', g.city_id,
                 'expires_at', g.expires_at,
                 'city', case when c.id is null then null else jsonb_build_object('name', c.name) end,
                 'role', case when r.id is null then null else jsonb_build_object('key', r.key) end))
          from public.role_grant g
          join me on me.id = g.staff_user_id
          left join public.city c on c.id = g.city_id
          left join public.role r on r.id = g.role_id
         where g.revoked_at is null), '[]'::jsonb),
    'modules',
      case when p_accounting_only then null else coalesce((
        select jsonb_agg(jsonb_build_object(
                 'key', m.key, 'label', m.label, 'section', m.section,
                 'href', m.href, 'sort', m.sort, 'icon', m.icon) order by m.sort)
          from public.console_module m), '[]'::jsonb) end,
    'access',
      coalesce((
        select jsonb_agg(jsonb_build_object(
                 'role_key', a.role_key, 'module_key', a.module_key,
                 'level', a.level, 'note', a.note))
          from public.role_module_access a
         where not p_accounting_only or a.module_key = 'finance'), '[]'::jsonb));
$$;

comment on function public.rpc_my_staff_session(boolean) is
  'The signed-in staff member''s console set-up in one call: staff row, grants, avatar path, modules and access matrix, read under the caller''s row security. Replaces five separate reads in apps/admin/lib/staff.ts (speed, 30 Nov 2026).';

revoke execute on function public.rpc_my_staff_session(boolean) from public, anon;
grant execute on function public.rpc_my_staff_session(boolean) to authenticated, service_role;
