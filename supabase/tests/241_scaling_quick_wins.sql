-- Scaling quick wins (20270325000100): the dispatch tick runs every ten
-- seconds (on its own connection until 20270369000100 moved it into the
-- one-a-minute fast tick), the run log keeps a day, the policies read
-- auth.uid() once, and the new indexes exist.

begin;
create extension if not exists pgtap with schema extensions;
select plan(9);

select ok(
  exists (select 1 from cron.job where jobname = 'fast-tick' and schedule = '* * * * *')
  and pg_get_functiondef('public.cron_fast_tick'::regproc) like '%dispatch.cron_advance_tick()%',
  'Dispatch ticks every ten seconds, inside the fast tick (one connection a minute since 20270369000100).');

select is(
  (select count(*)::int from cron.job where jobname = 'dispatch-advance'),
  0, 'Each tick is its own short call, no longer its own connection (20270369000100).');

select ok(
  (select command from cron.job where jobname = 'cron-run-log-trim') like '%1 day%',
  'The scheduler run log keeps one day (seven until 20270366000100).');

select ok(
  not has_function_privilege('anon', 'dispatch.cron_advance_tick()', 'execute')
  and not has_function_privilege('authenticated', 'dispatch.cron_advance_tick()', 'execute'),
  'Only the scheduler and the service role can run a tick.');

select lives_ok(
  $$ select dispatch.cron_advance_tick() $$,
  'A tick runs on an idle database.');

select ok(
  (select qual from pg_policies
    where tablename = 'booking' and policyname = 'booking_guest_read') like '%SELECT auth.uid()%',
  'The guest booking policy reads auth.uid() once per query.');

select is(
  (select count(*)::int from pg_policies
    where tablename = 'customer_engine_booking'
      and replace(coalesce(qual, '') || coalesce(with_check, ''), 'SELECT auth.uid()', '')
          like '%auth.uid()%'),
  0, 'No customer booking policy calls auth.uid() per row.');

select ok(
  to_regclass('public.property_qr_code_idx') is null and to_regclass('public.order_reference_idx') is null,
  'The duplicate indexes are gone.');

select is(
  (select count(*)::int from pg_class where relkind = 'i' and relname in (
    'order_branch_idx', 'order_zone_idx', 'order_item_catalogue_item_idx',
    'order_adjustment_order_idx', 'order_rating_rider_idx', 'payment_merchant_idx',
    'payment_guest_idx', 'customer_saved_merchant_idx', 'customer_saved_item_idx',
    'customer_engine_booking_merchant_idx', 'review_user_idx', 'stay_property_idx',
    'msg_message_author_idx', 'notification_outbox_log_idx')),
  14, 'The fourteen foreign-key indexes exist.');

select * from finish();
rollback;
