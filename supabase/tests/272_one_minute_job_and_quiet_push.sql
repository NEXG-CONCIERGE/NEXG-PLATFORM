-- One job for the every-minute workers, the two- and five-minute jobs on
-- separate minutes, and a push sender that calls out only when something is
-- due (20270366000100).

begin;
create extension if not exists pgtap with schema extensions;
select plan(8);

-- ------------------------------------------------------------ the schedule

select is(
  (select command from cron.job where jobname = 'minute-tick' and schedule = '* * * * *'),
  'call public.cron_minute_tick()',
  'One job runs the every-minute workers.');

select is(
  (select count(*)::int from cron.job
    where jobname in ('payments-worker', 'notify-dispatch', 'comms-tick', 'push-dispatch',
                      'api-webhooks', 'stay-release-expired-holds', 'merchant-live-emails',
                      'maps-rider-sharing-expire', 'review-shop-orders', 'cinema-worker')),
  0,
  'The ten separate minute jobs are gone.');

select ok(
  (select bool_and(pg_get_functiondef('public.cron_minute_tick'::regproc) like '%' || w || '%')
     from unnest(array['public.cron_payments_worker()', 'public.cron_notify_dispatch()',
                       'public.cron_comms_tick()', 'public.cron_push_dispatch()',
                       'public.fn_api_webhook_dispatch()', 'public.fn_stay_release_expired_holds()',
                       'public.cron_merchant_live_emails()', 'dispatch.maps_rider_share',
                       'public.cron_review_shop_orders()', 'public.cron_cinema_worker()']) w),
  'The minute tick runs all ten workers.');

select ok(
  not has_function_privilege('anon', 'public.cron_minute_tick()', 'execute')
  and not has_function_privilege('authenticated', 'public.cron_minute_tick()', 'execute'),
  'Only the scheduler and the service role can run the minute tick.');

select results_eq(
  $$ select jobname::text, schedule::text from cron.job
      where jobname in ('finance-projections', 'stay-payments-expire', 'paystack-sweep',
                        'payments-expire-unpaid', 'dispatch-zone-health', 'dispatch-zone-unpause',
                        'fraud-checks', 'finance-invariants', 'booking-release-stale',
                        'native-push-reminders')
      order by jobname $$,
  $$ values ('booking-release-stale', '4-59/5 * * * *'),
            ('dispatch-zone-health', '2-59/5 * * * *'),
            ('dispatch-zone-unpause', '2-59/5 * * * *'),
            ('finance-invariants', '4-59/5 * * * *'),
            ('finance-projections', '1-59/10 * * * *'),
            ('fraud-checks', '3-59/15 * * * *'),
            ('native-push-reminders', '*/5 * * * *'),
            ('payments-expire-unpaid', '1-59/5 * * * *'),
            ('paystack-sweep', '*/2 * * * *'),
            ('stay-payments-expire', '1-59/2 * * * *') $$,
  'The two- and five-minute jobs start on different minutes (finance projections every 10 and fraud checks every 15 since 20270386000300).');

-- ------------------------------------------------------- the push sender

select vault.create_secret('https://ci.example.supabase.co/functions/v1/native-push-dispatch',
                           'native_push_dispatch_url');
select vault.create_secret('ci-only-native-push-secret-0123456789abcdef',
                           'native_push_dispatch_secret');

select is(public.cron_native_push_dispatch(), false,
  'Nothing waiting: the sender is not called.');

insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
values ('00000000-0000-0000-0000-000000000000', 'a2720000-0000-4000-8000-000000000001',
        'authenticated', 'authenticated', 'push.272@example.com', '', now(), now(), now());

insert into native_push.installation (id, owner_id, proof_hash, app, platform, environment, token, locale, alerts)
values ('a2720000-0000-4000-8000-000000000002', 'a2720000-0000-4000-8000-000000000001',
        '\x00'::bytea, 'consumer', 'android', 'production', 'ci-token', 'en', true);

insert into native_push.delivery
  (installation_id, binding, surface, subject, subject_id, stage, terminal, expires_at, due_at)
values ('a2720000-0000-4000-8000-000000000002', 1, 'alert', 'account', gen_random_uuid(),
        'ci', false, clock_timestamp() + interval '1 hour', clock_timestamp() + interval '10 minutes');

select is(public.cron_native_push_dispatch(), false,
  'A delivery due later does not call the sender yet.');

insert into native_push.delivery
  (installation_id, binding, surface, subject, subject_id, stage, terminal, expires_at)
values ('a2720000-0000-4000-8000-000000000002', 1, 'alert', 'account', gen_random_uuid(),
        'ci', false, clock_timestamp() + interval '1 hour');

select is(public.cron_native_push_dispatch(), true,
  'A delivery that is due calls the sender.');

select * from finish();
rollback;
