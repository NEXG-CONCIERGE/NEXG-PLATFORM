-- Row-level security checks run once per query, not once per row (2026-11-30).
--
-- Most policies call an access function with no row values, for example
-- authz.is_super_admin(), auth.uid(), authz.staff_id() or
-- authz.has_role('finance'::text). Written bare, Postgres calls it again for
-- every row the query looks at: the console's menu read of role_module_access
-- (178 rows) took 267 ms on average for exactly that reason. Wrapped as
-- ( SELECT authz.is_super_admin() AS is_super_admin ), the planner runs it
-- once per query and reuses the answer (Supabase's "auth_rls_initplan"
-- advice). The answer is the same: these functions read only the caller's
-- identity, which does not change within a query.
--
-- This rewrites, in place (ALTER POLICY), every policy in public, dispatch and
-- audit that has such a bare call. Calls that pass a row column, for example
-- authz.works_merchant(merchant_id), are left alone. Each rewritten expression
-- is checked to differ from the original only by those wrappers; anything else
-- stops the migration. Commands, roles and permissive/restrictive are not
-- touched. Running it again changes nothing.

do $$
declare
  p record;
  v_call constant text :=
    '(?<!SELECT )((?:authz|auth)\.([a-z_]+)\(((?:''[^'']*''::[a-z_ ]+|NULL::[a-z_]+|, )*)\))';
  v_unwrap constant text :=
    '\( SELECT ((?:authz|auth)\.[a-z_]+\((?:''[^'']*''::[a-z_ ]+|NULL::[a-z_]+|, )*\)) AS [a-z_]+\)';
  v_qual text;
  v_check text;
  v_sql text;
  v_changed integer := 0;
begin
  for p in
    select n.nspname as sch, c.relname as tbl, pol.polname as name,
           pg_get_expr(pol.polqual, pol.polrelid) as qual,
           pg_get_expr(pol.polwithcheck, pol.polrelid) as wcheck
      from pg_policy pol
      join pg_class c on c.oid = pol.polrelid
      join pg_namespace n on n.oid = c.relnamespace
     where n.nspname in ('public', 'dispatch', 'audit')
     order by 1, 2, 3
  loop
    v_qual := regexp_replace(p.qual, v_call, '( SELECT \1 AS \2)', 'g');
    v_check := regexp_replace(p.wcheck, v_call, '( SELECT \1 AS \2)', 'g');

    if v_qual is not distinct from p.qual and v_check is not distinct from p.wcheck then
      continue;
    end if;

    /* Only wrappers were added: with every wrapper taken off, old and new
       are the same text (some policies already had a wrapped auth.uid()). */
    if regexp_replace(v_qual, v_unwrap, '\1', 'g') is distinct from regexp_replace(p.qual, v_unwrap, '\1', 'g')
       or regexp_replace(v_check, v_unwrap, '\1', 'g') is distinct from regexp_replace(p.wcheck, v_unwrap, '\1', 'g') then
      raise exception 'Policy %.%.% would change beyond the wrappers; stopping.', p.sch, p.tbl, p.name;
    end if;

    v_sql := format('alter policy %I on %I.%I', p.name, p.sch, p.tbl);
    if v_qual is not null then
      v_sql := v_sql || format(' using (%s)', v_qual);
    end if;
    if v_check is not null then
      v_sql := v_sql || format(' with check (%s)', v_check);
    end if;
    execute v_sql;
    v_changed := v_changed + 1;
  end loop;

  raise notice 'Policies rewritten to check once per query: %', v_changed;
end;
$$;
