-- Grants tidy-up from the December 2026 security review.
--
-- A public function is executable by PUBLIC unless a migration takes that
-- away, so each grant below is removed from `public` as well as the named roles.

-- 1. Machine translations are stored by the website's server only
--    (apps/web/lib/i18n/translation-writer.ts).
revoke execute on function public.rpc_translations_put(text, jsonb) from public, anon, authenticated;
grant execute on function public.rpc_translations_put(text, jsonb) to service_role;

-- 2. Reached by signed-in merchants through fn_merchant_required_docs; not a
--    visitor's call.
revoke execute on function public.fn_merchant_onboarding_docs(uuid, text) from public, anon;
grant execute on function public.fn_merchant_onboarding_docs(uuid, text) to authenticated, service_role;

-- 3. A fixed search_path (advisor 0011). It reads no tables, so an empty path
--    changes nothing it does. cron_minute_tick keeps its own: it commits
--    between workers, and a function with a SET clause may not commit.
alter function public.fn_email_route_for(text) set search_path = '';

-- 4. The careers console views read as the caller, so the hr tables' own
--    row policies (job_read, application_read, offer_read, ...) decide what a
--    signed-in person sees, as they already do for the tables themselves.
alter view hr.console_jobs_v set (security_invoker = true);
alter view hr.console_applicants_v set (security_invoker = true);
alter view hr.console_metrics_v set (security_invoker = true);
alter view hr.console_badges_v set (security_invoker = true);

-- 5. The public API reads orders with the service role and meters the call
--    first; like rpc_order_place_api and rpc_order_cancel_api, the read is not
--    a signed-in user's call.
revoke execute on function public.rpc_order_read_api(text, uuid, integer, timestamptz, uuid) from public, anon, authenticated;
grant execute on function public.rpc_order_read_api(text, uuid, integer, timestamptz, uuid) to service_role;

-- 6. Outbound HTTP is for NexG's own functions, which run as their owner.
do $$
declare
  f regprocedure;
begin
  for f in
    select p.oid::regprocedure
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'net'
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f);
  end loop;
end
$$;
