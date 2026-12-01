-- Manual rollback for 20270369000100_one_connection_for_the_second_jobs.sql.
--
-- This file lives outside supabase/migrations because it must never be
-- applied automatically. It deletes no data: it puts the three sub-minute
-- jobs back exactly as they were (same names, schedules and commands) and
-- removes fast-tick and its procedure. A fast-tick run that is in progress
-- finishes its minute; the advisory lock it holds goes with its connection.

begin;

select cron.unschedule('fast-tick')
 where exists (select 1 from cron.job where jobname = 'fast-tick');

select cron.schedule('native-push-dispatch', '5 seconds',
  $cron$select public.cron_native_push_dispatch()$cron$);
select cron.schedule('dispatch-advance', '10 seconds',
  $cron$select dispatch.cron_advance_tick()$cron$);
select cron.schedule('review-rider-demo', '15 seconds',
  $cron$select public.cron_review_rider_demo()$cron$);

drop procedure if exists public.cron_fast_tick();

commit;
