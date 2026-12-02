-- Security test grants (20270381000100).
--
--   1. Site text: a visitor (anon) or any signed-in user cannot store a translation;
--      the server key can.
--   2. A visitor cannot read which licences a business said it holds; a signed-in
--      merchant path still can.
--   3. fn_email_route_for has a fixed search_path and routes as before.
--   4. Nobody calling with a public or user key may send HTTP from the database.

begin;
create extension if not exists pgtap with schema extensions;
select plan(14);

-- 1.
set local role anon;
select throws_ok(
  $$ select public.rpc_translations_put('sw', '[{"key":"security.test","source":"Home","translated":"x"}]'::jsonb) $$,
  '42501', null, 'a visitor cannot store site text');
reset role;

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"5ec00000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":true}', true);
select throws_ok(
  $$ select public.rpc_translations_put('sw', '[{"key":"security.test","source":"Home","translated":"x"}]'::jsonb) $$,
  '42501', null, 'a signed-in user cannot store site text');
reset role;

set local role service_role;
select is(
  public.rpc_translations_put('sw', '[{"key":"security.test","source":"Home","translated":"Nyumbani"}]'::jsonb),
  1, 'the server key stores a translation');
reset role;

select ok(not has_function_privilege('anon', 'public.rpc_translations_put(text, jsonb)', 'EXECUTE'),
  'anon has no execute on rpc_translations_put, not even through PUBLIC');

-- 2.
select ok(not has_function_privilege('anon', 'public.fn_merchant_onboarding_docs(uuid, text)', 'EXECUTE'),
  'a visitor cannot ask which licences a business holds');
select ok(has_function_privilege('authenticated', 'public.fn_merchant_onboarding_docs(uuid, text)', 'EXECUTE'),
  'the signed-in merchant path (fn_merchant_required_docs) still reaches it');

-- 3.
select ok((select proconfig @> array['search_path=""'] from pg_proc
            where oid = 'public.fn_email_route_for(text)'::regprocedure),
  'fn_email_route_for has a fixed, empty search_path');
select is(public.fn_email_route_for('bell_order.cancelled'), 'guest_updates', 'and still routes as before');

-- 4. Careers console views follow the hr tables' row policies.
select is((select count(*)::int from pg_class c join pg_namespace n on n.oid = c.relnamespace
            where n.nspname = 'hr' and c.relname in ('console_jobs_v', 'console_applicants_v', 'console_metrics_v', 'console_badges_v')
              and c.reloptions @> array['security_invoker=true']), 4,
  'the four careers console views read as the caller');

-- 5. Order reads for the API are the service role's.
select ok(not has_function_privilege('authenticated', 'public.rpc_order_read_api(text, uuid, integer, timestamptz, uuid)', 'EXECUTE'),
  'a signed-in user cannot read API orders around the rate limit');
select ok(has_function_privilege('service_role', 'public.rpc_order_read_api(text, uuid, integer, timestamptz, uuid)', 'EXECUTE'),
  'the API (service role) still reads orders');

-- 6.
select ok(not has_function_privilege('anon', 'net.http_post(text, jsonb, jsonb, jsonb, integer)', 'EXECUTE'),
  'anon cannot send HTTP from the database');
select ok(not has_function_privilege('authenticated', 'net.http_get(text, jsonb, jsonb, integer)', 'EXECUTE'),
  'a signed-in user cannot send HTTP from the database');
select ok(has_function_privilege('postgres', 'net.http_post(text, jsonb, jsonb, jsonb, integer)', 'EXECUTE'),
  'NexG''s own functions (owned by postgres) still can');

select * from finish();
rollback;
