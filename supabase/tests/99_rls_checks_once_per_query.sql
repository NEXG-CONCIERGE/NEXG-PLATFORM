-- Row-level security checks without row values run once per query (20270353000100).
-- A policy added later with a bare authz.x() / auth.uid() call fails here: wrap
-- it as ( SELECT authz.x() ), or the check runs again for every row.

begin;
create extension if not exists pgtap with schema extensions;
select plan(2);

select is(
  (select count(*)::int
     from pg_policy pol
     join pg_class c on c.oid = pol.polrelid
     join pg_namespace n on n.oid = c.relnamespace,
     lateral (select coalesce(pg_get_expr(pol.polqual, pol.polrelid), '') || ' ' ||
                     coalesce(pg_get_expr(pol.polwithcheck, pol.polrelid), '') as expr) e
    where n.nspname in ('public', 'dispatch', 'audit')
      and e.expr ~ '(?<!SELECT )(?:authz|auth)\.[a-z_]+\((?:''[^'']*''::[a-z_ ]+|NULL::[a-z_]+|, )*\)'),
  0,
  'No policy calls an access check with no row values once per row.');

select ok(
  (select pg_get_expr(pol.polqual, pol.polrelid) like '%SELECT authz.staff_id()%'
     from pg_policy pol
    where pol.polrelid = 'public.role_module_access'::regclass
      and pol.polname = 'role_module_access_read_staff'),
  'The console menu read checks staff once per query.');

select * from finish();
rollback;
