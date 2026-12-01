-- The merchant session gate is worked out once per query, not once per row
-- (1 Dec 2026). Row-level security stays on for every table, no policy is
-- added or removed, and no role sees a row it did not see before.
--
-- What was slow
--
-- Fifty tables carry the restrictive policy merchant_application_session_gate:
--
--     authz.merchant_application_record_session_valid(merchant_id)
--
-- which means "this merchant has no application, or the caller's sign-in is
-- still current". The second half is the same answer for every row: it is
-- about the caller, not the row. But it was asked again for each row, and
-- each asking runs authz.merchant_application_session(), a function of about
-- seven lookups (the user, the sign-in session, staff, membership, two
-- settings, last activity). Reading the console's merchant directory, 27 rows
-- out of 57 merchants, touched 2,143 pages and took 60 ms alone on an idle
-- database; under two or three people's traffic the same read averaged 1.4 s,
-- and on 1 Dec 2026 such reads filled the API's ten connections until more
-- than a hundred queries were cancelled at the 8-second limit.
--
-- Twelve more tables carry merchant_application_operational_gate
-- (authz.merchant_application_operational_read_allowed), which asks the same
-- session question twice per row.
--
-- What changes
--
-- Each of those 62 policy expressions is rewritten in place (ALTER POLICY)
-- into the same rule with the caller's half lifted out:
--
--     ( SELECT authz.merchant_application_session_valid() )
--       OR NOT authz.merchant_has_application(merchant_id)
--
-- The wrapped call has no row value, so Postgres runs it once per query and
-- reuses the answer. For a current sign-in, the normal case, the row half is
-- not evaluated at all. The truth table is unchanged:
--
--     old:  not has_application(row)  OR  session_valid
--     new:  session_valid             OR  not has_application(row)
--
-- and for the operational gate:
--
--     old:  not has_application(row)
--             OR exists(approved application for row, merchant not stopped,
--                       session valid, session not anonymous)
--     new:  not has_application(row)
--             OR ( session valid and not anonymous        -- once per query
--                  AND approved application for row, merchant not stopped )
--
-- The two original functions stay as they are: database functions call them,
-- and supabase/tests/99_merchant_session_gate_once_per_query.sql compares
-- them with the new expressions, row by row, for staff, a merchant member
-- with a current and an expired sign-in, a customer and an unknown session.
--
-- The rewrite checks itself: every policy it touches must be exactly one of
-- the two known expressions, and anything else stops the migration. Commands,
-- roles and permissive/restrictive are not touched. Running it again changes
-- nothing.
--
-- Rollback: supabase/rollback/20270367000100_merchant_session_gate_once_per_query.sql.

-- 1. The caller's half: one answer per query --------------------------------

create or replace function authz.merchant_application_session_valid()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((authz.merchant_application_session() ->> 'valid')::boolean, false)
$$;

comment on function authz.merchant_application_session_valid() is
  'Whether the caller''s sign-in is current for merchant records. The caller''s half of the session gate: no row value, so a policy wraps it in ( SELECT ... ) and it runs once per query.';

create or replace function authz.merchant_application_session_operational()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((s.v ->> 'valid')::boolean, false)
     and not coalesce((s.v ->> 'anonymous')::boolean, true)
    from (select authz.merchant_application_session() as v) s
$$;

comment on function authz.merchant_application_session_operational() is
  'Whether the caller''s sign-in is current and not anonymous. The caller''s half of the operational gate; wrapped in ( SELECT ... ) by the policies, so it runs once per query.';

-- 2. The row's half: one cheap lookup, no session work ----------------------

create or replace function authz.merchant_has_application(p_merchant_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.merchant_application where merchant_id = p_merchant_id)
$$;

comment on function authz.merchant_has_application(uuid) is
  'Whether this merchant came through the application form. The row''s half of the session and operational gates.';

create or replace function authz.merchant_application_is_operational(p_merchant_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from public.merchant_application a
      join public.merchant m on m.id = a.merchant_id
     where a.merchant_id = p_merchant_id
       and a.review_state = 'approved'
       and a.approved_revision = a.revision
       and a.submitted_revision = a.revision
       and m.status::text not in ('paused', 'delisted', 'suspended')
  )
$$;

comment on function authz.merchant_application_is_operational(uuid) is
  'Whether this merchant''s application is approved at its current revision and the merchant is not paused, delisted or suspended. The row''s half of the operational gate.';

-- The same reach as the functions they stand in for: signed-in callers only.
revoke all on function authz.merchant_application_session_valid() from public, anon;
revoke all on function authz.merchant_application_session_operational() from public, anon;
revoke all on function authz.merchant_has_application(uuid) from public, anon;
revoke all on function authz.merchant_application_is_operational(uuid) from public, anon;
grant execute on function authz.merchant_application_session_valid() to authenticated;
grant execute on function authz.merchant_application_session_operational() to authenticated;
grant execute on function authz.merchant_has_application(uuid) to authenticated;
grant execute on function authz.merchant_application_is_operational(uuid) to authenticated;

-- 3. Rewrite the policies in place ------------------------------------------

do $$
declare
  p record;
  v_session constant text :=
    '^authz\.merchant_application_record_session_valid\(([a-z_]+)\)$';
  v_operational constant text :=
    '^authz\.merchant_application_operational_read_allowed\(([a-z_]+)\)$';
  v_qual text;
  v_check text;
  v_sql text;
  v_session_done integer := 0;
  v_operational_done integer := 0;
begin
  for p in
    select n.nspname as sch, c.relname as tbl, pol.polname as name,
           pg_get_expr(pol.polqual, pol.polrelid) as qual,
           pg_get_expr(pol.polwithcheck, pol.polrelid) as wcheck
      from pg_policy pol
      join pg_class c on c.oid = pol.polrelid
      join pg_namespace n on n.oid = c.relnamespace
     where coalesce(pg_get_expr(pol.polqual, pol.polrelid), '') || ' ' ||
           coalesce(pg_get_expr(pol.polwithcheck, pol.polrelid), '')
           ~ 'authz\.merchant_application_(record_session_valid|operational_read_allowed)\('
     order by 1, 2, 3
  loop
    /* Exactly one of the two known expressions, in both places, or stop:
       a policy that mixes the gate into a longer rule is not rewritten by
       pattern. */
    if p.qual ~ v_session and (p.wcheck is null or p.wcheck ~ v_session) then
      v_qual := regexp_replace(p.qual, v_session,
        '(( SELECT authz.merchant_application_session_valid() AS merchant_application_session_valid) OR (NOT authz.merchant_has_application(\1)))');
      v_check := regexp_replace(p.wcheck, v_session,
        '(( SELECT authz.merchant_application_session_valid() AS merchant_application_session_valid) OR (NOT authz.merchant_has_application(\1)))');
      v_session_done := v_session_done + 1;
    elsif p.qual ~ v_operational and (p.wcheck is null or p.wcheck ~ v_operational) then
      v_qual := regexp_replace(p.qual, v_operational,
        '((NOT authz.merchant_has_application(\1)) OR (( SELECT authz.merchant_application_session_operational() AS merchant_application_session_operational) AND authz.merchant_application_is_operational(\1)))');
      v_check := regexp_replace(p.wcheck, v_operational,
        '((NOT authz.merchant_has_application(\1)) OR (( SELECT authz.merchant_application_session_operational() AS merchant_application_session_operational) AND authz.merchant_application_is_operational(\1)))');
      v_operational_done := v_operational_done + 1;
    else
      raise exception
        'Policy %.%.% uses a merchant gate inside a longer rule; rewrite it by hand. using: %  with check: %',
        p.sch, p.tbl, p.name, p.qual, p.wcheck;
    end if;

    v_sql := format('alter policy %I on %I.%I using (%s)', p.name, p.sch, p.tbl, v_qual);
    if v_check is not null then
      v_sql := v_sql || format(' with check (%s)', v_check);
    end if;
    execute v_sql;
  end loop;

  raise notice 'Session gates rewritten: %; operational gates rewritten: %',
    v_session_done, v_operational_done;
end;
$$;
