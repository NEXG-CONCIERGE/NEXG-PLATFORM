-- Rollback for 20270367000100_merchant_session_gate_once_per_query.sql.
--
-- Puts the two gates back to the per-row functions, which the migration left
-- defined, then drops the four helper functions. Run by hand; it is not part
-- of the migration history.

do $$
declare
  p record;
  v_session constant text :=
    '^\(\( SELECT authz\.merchant_application_session_valid\(\) AS merchant_application_session_valid\) OR \(NOT authz\.merchant_has_application\(([a-z_]+)\)\)\)$';
  v_operational constant text :=
    '^\(\(NOT authz\.merchant_has_application\(([a-z_]+)\)\) OR \(\( SELECT authz\.merchant_application_session_operational\(\) AS merchant_application_session_operational\) AND authz\.merchant_application_is_operational\(\1\)\)\)$';
  v_qual text;
  v_check text;
  v_sql text;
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
           ~ 'authz\.merchant_(has_application|application_is_operational)\('
     order by 1, 2, 3
  loop
    if p.qual ~ v_session then
      v_qual := regexp_replace(p.qual, v_session,
        'authz.merchant_application_record_session_valid(\1)');
      v_check := regexp_replace(p.wcheck, v_session,
        'authz.merchant_application_record_session_valid(\1)');
    elsif p.qual ~ v_operational then
      v_qual := regexp_replace(p.qual, v_operational,
        'authz.merchant_application_operational_read_allowed(\1)');
      v_check := regexp_replace(p.wcheck, v_operational,
        'authz.merchant_application_operational_read_allowed(\1)');
    else
      raise exception 'Policy %.%.% is not one of the two rewritten gates; put it back by hand.',
        p.sch, p.tbl, p.name;
    end if;
    v_sql := format('alter policy %I on %I.%I using (%s)', p.name, p.sch, p.tbl, v_qual);
    if v_check is not null then
      v_sql := v_sql || format(' with check (%s)', v_check);
    end if;
    execute v_sql;
  end loop;
end;
$$;

drop function if exists authz.merchant_application_session_valid();
drop function if exists authz.merchant_application_session_operational();
drop function if exists authz.merchant_has_application(uuid);
drop function if exists authz.merchant_application_is_operational(uuid);
