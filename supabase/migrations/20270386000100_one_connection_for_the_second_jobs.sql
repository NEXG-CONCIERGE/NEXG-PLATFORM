-- One connection a minute for the five- and ten-second jobs (database
-- slowdowns of 1 Dec 2026, 06:12-06:24 and 08:53-09:12 UTC, and of 2 Dec,
-- 11:10, 11:15, 11:42, 12:15 and 12:55-13:07 UTC, each with pg_cron "job
-- startup timeout" on these jobs).
--
-- Written as 20270369000100 on 1 Dec, renumbered 20270370000100 and then
-- 20270386000100 at the release gate's request, and changed on 2 Dec for
-- 20270379000100, which runs the review rider demo every 5 seconds (it was
-- 15): the demo keeps its 5 seconds here.
--
-- What production showed (pg_stat_statements since the 30 Nov 15:17 restart,
-- 18.4 hours; postgres_logs; cron.job_run_details):
--   * The database server is the Free plan's Nano: shared CPU, 0.5 GB of
--     memory, 60 connections. Average statement time is low (6.6% of one CPU),
--     but at a few hundred portal requests a minute the whole server stalls:
--     cron runs that normally take 10-30 ms took 10-40 s, a bare set_config()
--     took up to 1.7 s, and pg_cron could not open its connections within its
--     startup timeout (no "too many clients" errors on 1 Dec, so the slots
--     were there; the server was too busy to fork and start a backend).
--   * pg_cron runs every job on a new connection (cron.use_background_workers
--     is off, and this server has only six worker processes, so turning it on
--     is not an option). The three sub-minute jobs alone open 22 connections a
--     minute: native-push-dispatch every 5 s, dispatch-advance every 10 s and
--     review-rider-demo every 15 s (1 Dec). That is most of the 40 new connections a
--     minute the server saw (44,389 sessions in 18.4 hours).
--   * Each of those connections starts cold: every function is compiled and
--     every statement planned again. With nothing to do, dispatch's tick still
--     cost 38 ms and 1,800 buffer reads a run (6,579 runs), the review rider
--     demo 47 ms and 2,600 (3,385 runs). Scheduled jobs were 37% of all
--     database statement time (1,610 s of 4,393 s); these three alone took
--     511 s over 23,554 runs.
--   * In a stall the scheduler keeps starting all of them on time, so 5 to 10
--     jobs at once sit on the slow server and slow it further.
--   * Since 20270379000100 the review rider demo runs every 5 s, so the three
--     jobs now open 30 connections a minute (12 + 6 + 12).
--
-- The change: one job, fast-tick, starts each minute and does the same work
-- on that one connection, then ends before the next minute:
--   every 5 s   public.cron_native_push_dispatch()
--   every 5 s   public.cron_review_rider_demo()
--   every 10 s  dispatch.cron_advance_tick()
-- The three functions are unchanged and keep their cadence. Each call commits
-- on its own, so now() is current for every call, nothing is held between
-- calls, and a failed call is rolled back alone; the run is marked failed
-- afterwards with the names of the calls that failed, as minute-tick does.
-- Going online still offers the review rider a demo at once: that is the
-- trigger 20270379000100 added, not this timer.
--
-- This is not the old dispatch loop: cron_advance_minute (replaced by
-- 20270325000100) ran six ticks inside ONE transaction, so now() stood still
-- and its row locks lasted 50 s. Here every call is its own transaction. What
-- stays from the old design is one connection that is busy (mostly sleeping)
-- for 55 s of each minute, instead of 30 connection starts.
--
-- In a slow minute a call that overruns its slot makes the loop skip the
-- slots it missed, as the scheduler would; it never runs calls back to back
-- to catch up, and it never opens a second connection.
--
-- Expected effect: about 29 fewer connection starts a minute (42,000 a day);
-- the three functions are compiled and planned once a minute instead of 30
-- times; about 29 fewer run-log rows a minute (each one an insert and two
-- updates, which Realtime's change decoder reads too); and at most one
-- connection for this work during a stall.

-- 1. The procedure ---------------------------------------------------------

/*
 * No SET clause and no SECURITY DEFINER: a procedure with either cannot
 * commit. Every name below is schema-qualified instead, and only the
 * scheduler (postgres) and the service role may call it. The three calls are
 * security definer functions with an empty search path of their own.
 */
create or replace procedure public.cron_fast_tick()
language plpgsql
as $$
declare
  v_minute timestamptz := date_trunc('minute', clock_timestamp());
  v_slot integer;
  v_now timestamptz;
  v_wait double precision;
  v_failures integer := 0;
  v_failed jsonb := '{}'::jsonb;
begin
  /* One loop at a time, however it was started. A session lock holds across
     the commits below and is released with the connection. */
  if not pg_catalog.pg_try_advisory_lock(pg_catalog.hashtext('public.cron_fast_tick')) then
    return;
  end if;

  /* Twelve five-second slots, :00 to :55 of the minute this run started in.
     A run that starts late (the scheduler was busy) begins at the current slot. */
  v_slot := floor(extract(epoch from clock_timestamp() - v_minute) / 5)::integer;

  while v_slot <= 11 loop
    begin
      perform public.cron_native_push_dispatch();
    exception when others then
      v_failures := v_failures + 1;
      v_failed := v_failed || jsonb_build_object('cron_native_push_dispatch', sqlerrm);
    end;
    commit;

    begin
      perform public.cron_review_rider_demo();
    exception when others then
      v_failures := v_failures + 1;
      v_failed := v_failed || jsonb_build_object('cron_review_rider_demo', sqlerrm);
    end;
    commit;

    if v_slot % 2 = 0 then
      begin
        perform dispatch.cron_advance_tick();
      exception when others then
        v_failures := v_failures + 1;
        v_failed := v_failed || jsonb_build_object('dispatch.cron_advance_tick', sqlerrm);
      end;
      commit;
    end if;

    /* The next slot that has not started yet, or the current one if this
       pass ran over into it. Missed slots are skipped, not caught up. */
    v_now := clock_timestamp();
    v_slot := greatest(v_slot + 1, floor(extract(epoch from v_now - v_minute) / 5)::integer);
    exit when v_slot > 11;

    v_wait := extract(epoch from (v_minute + make_interval(secs => v_slot * 5)) - v_now);
    if v_wait > 0 then
      perform pg_catalog.pg_sleep(v_wait);
    end if;
    /* The sleep's transaction ends here, so the next call starts a fresh one. */
    commit;
  end loop;

  perform pg_catalog.pg_advisory_unlock(pg_catalog.hashtext('public.cron_fast_tick'));

  if v_failures > 0 then
    raise exception 'fast-tick: % failed call(s) this minute; last error per job: %',
      v_failures, v_failed::text;
  end if;
end;
$$;

comment on procedure public.cron_fast_tick() is
  'The five- and ten-second jobs (push sender and review rider demo every 5 s, dispatch tick every 10 s) on one connection a minute, each call committed on its own (1 and 2 Dec 2026 slowdowns). Scheduled as cron job fast-tick. Replaces native-push-dispatch, dispatch-advance and review-rider-demo.';

revoke all on procedure public.cron_fast_tick() from public, anon, authenticated;
grant execute on procedure public.cron_fast_tick() to service_role;

-- 2. The schedule ----------------------------------------------------------

do $do$
begin
  if to_regnamespace('cron') is null then
    raise notice 'pg_cron is not installed here; the schedule is unchanged.';
    return;
  end if;

  perform cron.unschedule(j.jobname)
     from cron.job j
    where j.jobname in ('native-push-dispatch', 'dispatch-advance', 'review-rider-demo');
  perform cron.schedule('fast-tick', '* * * * *', 'call public.cron_fast_tick()');
end
$do$;
