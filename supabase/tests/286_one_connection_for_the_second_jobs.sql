-- The five- and ten-second jobs run on one connection a minute
-- (20270386000100). The procedure commits, so it cannot be called inside this
-- test's transaction; its shape and the schedule are checked instead, and the
-- three calls it makes are tested in 119, 241, 268, 269, 272 and 274.

begin;
create extension if not exists pgtap with schema extensions;
select plan(7);

select is(
  (select command from cron.job where jobname = 'fast-tick' and schedule = '* * * * *'),
  'call public.cron_fast_tick()',
  'One job a minute runs the sub-minute work.');

select is(
  (select count(*)::int from cron.job
    where jobname in ('native-push-dispatch', 'dispatch-advance', 'review-rider-demo')),
  0,
  'The three jobs that each opened a connection every 5 or 10 seconds are gone.');

select is(
  (select count(*)::int from cron.job where schedule ~ '^\s*\d+\s+seconds?\s*$'),
  0,
  'No job is scheduled in seconds: each run is a new connection on this server.');

select ok(
  (select bool_and(pg_get_functiondef('public.cron_fast_tick'::regproc) like '%' || w || '%')
     from unnest(array['public.cron_native_push_dispatch()',
                       'dispatch.cron_advance_tick()',
                       'public.cron_review_rider_demo()']) w),
  'The fast tick runs all three.');

select ok(
  (select p.prokind = 'p' and not p.prosecdef and p.proconfig is null
     from pg_proc p where p.oid = 'public.cron_fast_tick'::regproc),
  'A procedure with no SET clause and no definer rights, so it can commit after each call.');

select ok(
  (select d ~ 'v_slot % 2 = 0' and d !~ 'v_slot % 3'
      and strpos(d, 'public.cron_review_rider_demo()') < strpos(d, 'v_slot % 2 = 0')
     from pg_get_functiondef('public.cron_fast_tick'::regproc) d),
  'The review demo runs every slot (5 s, as 20270379000100 set it) and dispatch every second slot (10 s).');

select ok(
  not has_function_privilege('anon', 'public.cron_fast_tick()', 'execute')
  and not has_function_privilege('authenticated', 'public.cron_fast_tick()', 'execute'),
  'Only the scheduler and the service role can run the fast tick.');

select * from finish();
rollback;
