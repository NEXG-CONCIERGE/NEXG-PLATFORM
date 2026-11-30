-- Fewer scheduler connections at once, and no push round trip when nothing is
-- waiting (owner's ask, 30 Nov 2026: "lightning fast portals and admin and
-- every part of the app").
--
-- What the live logs showed on 30 Nov 2026:
--   * Up to 22 jobs start in the same second every five minutes, each on its
--     own database connection (20 within 70 ms at 19:50:00 UTC).
--   * In calm hours they all finish within a second and slow nothing down.
--     In the busy afternoon the database was overloaded: the same jobs took
--     10-14 s each, the database ran out of its 60 connections ("sorry, too
--     many clients already", 67 times) and sign-in waited up to 95 s. Jobs that
--     start together and run long hold the most connections exactly when they
--     are scarce.
--   * The push sender asked its edge function every 5 seconds whether anything
--     was waiting: about 16,700 edge calls a day, each running the full claim
--     query, almost always with nothing to send.
--
-- 1. The ten every-minute workers run as one job, minute-tick, one after
--    another on one connection. It is a procedure so each worker still commits
--    on its own: one that fails is rolled back alone, the rest still run, and
--    the run is marked failed afterwards with the names of the workers that
--    failed, so the scheduler's history still shows it.
-- 2. The two- and five-minute jobs keep their frequency but start on
--    different minutes, so no minute starts more than a handful of jobs.
-- 3. cron_native_push_dispatch still runs every 5 seconds, but calls the edge
--    function only when fn_native_push_claim would find something: a delivery
--    that is due, has expired or has used its attempts. Same delivery times,
--    no idle calls.
-- 4. The scheduler's run log keeps one day instead of seven (it was 100 MB,
--    more than all the business data together).

-- 1. One job for the every-minute workers ----------------------------------

/*
 * No SET clause: a procedure that has one cannot commit. Every name below is
 * schema-qualified instead, and only the scheduler (postgres) and the service
 * role may call it. The order puts money first and the slowest worker
 * (cinemas, up to 2.5 s) last, so it never delays the others.
 */
create or replace procedure public.cron_minute_tick()
language plpgsql
as $$
declare
  v_failed text[] := '{}';
begin
  begin
    perform public.cron_payments_worker();
  exception when others then
    v_failed := v_failed || ('cron_payments_worker: ' || sqlerrm);
  end;
  commit;

  begin
    perform public.cron_notify_dispatch();
  exception when others then
    v_failed := v_failed || ('cron_notify_dispatch: ' || sqlerrm);
  end;
  commit;

  begin
    perform public.cron_comms_tick();
  exception when others then
    v_failed := v_failed || ('cron_comms_tick: ' || sqlerrm);
  end;
  commit;

  begin
    perform public.cron_push_dispatch();
  exception when others then
    v_failed := v_failed || ('cron_push_dispatch: ' || sqlerrm);
  end;
  commit;

  begin
    perform public.fn_api_webhook_dispatch();
  exception when others then
    v_failed := v_failed || ('fn_api_webhook_dispatch: ' || sqlerrm);
  end;
  commit;

  begin
    perform public.fn_stay_release_expired_holds();
  exception when others then
    v_failed := v_failed || ('fn_stay_release_expired_holds: ' || sqlerrm);
  end;
  commit;

  begin
    perform public.cron_merchant_live_emails();
  exception when others then
    v_failed := v_failed || ('cron_merchant_live_emails: ' || sqlerrm);
  end;
  commit;

  begin
    delete from dispatch.maps_rider_share
     where lease_expires_at <= clock_timestamp() or expires_at <= clock_timestamp();
  exception when others then
    v_failed := v_failed || ('maps rider sharing expiry: ' || sqlerrm);
  end;
  commit;

  begin
    perform public.cron_review_shop_orders();
  exception when others then
    v_failed := v_failed || ('cron_review_shop_orders: ' || sqlerrm);
  end;
  commit;

  begin
    perform public.cron_cinema_worker();
  exception when others then
    v_failed := v_failed || ('cron_cinema_worker: ' || sqlerrm);
  end;
  commit;

  if cardinality(v_failed) > 0 then
    raise exception 'minute-tick: % of 10 workers failed: %',
      cardinality(v_failed), array_to_string(v_failed, '; ');
  end if;
end;
$$;

comment on procedure public.cron_minute_tick() is
  'The every-minute workers, one after another on one connection, each committed on its own (speed, 30 Nov 2026). Scheduled as cron job minute-tick. Replaces ten separate every-minute jobs.';

revoke all on procedure public.cron_minute_tick() from public, anon, authenticated;
grant execute on procedure public.cron_minute_tick() to service_role;

-- 3. The push sender calls out only when there is something to do ----------

create or replace function public.cron_native_push_dispatch()
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_url text;
  v_secret text;
begin
  /* The rows fn_native_push_claim would touch: due, expired or out of
     attempts, and not leased. Read through native_push_due (result is null),
     which holds only the open rows. Nothing there, nothing to send. */
  if not exists (
    select 1
      from native_push.delivery d
     where d.result is null
       and coalesce(d.lease_until, '-infinity') <= clock_timestamp()
       and (d.due_at <= clock_timestamp()
            or d.expires_at <= clock_timestamp()
            or d.attempts >= 6)
  ) then
    return false;
  end if;

  select decrypted_secret into v_url from vault.decrypted_secrets where name = 'native_push_dispatch_url';
  select decrypted_secret into v_secret from vault.decrypted_secrets where name = 'native_push_dispatch_secret';
  if coalesce(v_url, '') !~ '^https://[^/]+/functions/v1/native-push-dispatch$'
      or coalesce(length(v_secret), 0) < 32 then
    return false;
  end if;
  perform net.http_post(
    url := v_url,
    headers := jsonb_build_object('content-type', 'application/json', 'x-native-push-secret', v_secret),
    body := '{}'::jsonb,
    timeout_milliseconds := 20000
  );
  return true;
end
$$;

revoke execute on function public.cron_native_push_dispatch() from public, anon, authenticated;
grant execute on function public.cron_native_push_dispatch() to service_role;

-- 1, 2 and 4. The schedule -------------------------------------------------

do $do$
begin
  if to_regnamespace('cron') is null then
    raise notice 'pg_cron is not installed here; the schedule is unchanged.';
    return;
  end if;

  /* 1. Ten every-minute jobs become one. */
  perform cron.unschedule(j.jobname)
     from cron.job j
    where j.jobname in ('payments-worker', 'notify-dispatch', 'comms-tick', 'push-dispatch',
                        'api-webhooks', 'stay-release-expired-holds', 'merchant-live-emails',
                        'maps-rider-sharing-expire', 'review-shop-orders', 'cinema-worker');
  perform cron.schedule('minute-tick', '* * * * *', 'call public.cron_minute_tick()');

  /* 2. Same frequency, different minutes. The two-minute rebuild and stay
     payment expiry move to odd minutes; the Paystack sweep stays on even ones. */
  perform cron.schedule('finance-projections', '1-59/2 * * * *', 'select public.cron_fin_rebuild()');
  perform cron.schedule('stay-payments-expire', '1-59/2 * * * *', 'select public.cron_expire_stay_payments()');

  /* Five-minute jobs: one or two per minute instead of seven at :00 and :05.
     Push reminders stay on :00, :05 and so on. Zone health and unpause keep
     running together, as before. */
  perform cron.schedule('payments-expire-unpaid', '1-59/5 * * * *', 'select public.cron_expire_unpaid_mpesa_orders()');
  perform cron.schedule('dispatch-zone-health', '2-59/5 * * * *', 'select dispatch.cron_zone_health()');
  perform cron.schedule('dispatch-zone-unpause', '2-59/5 * * * *', 'select dispatch.cron_zone_unpause()');
  perform cron.schedule('fraud-checks', '3-59/5 * * * *', 'select public.fn_fraud_sweep()');
  perform cron.schedule('finance-invariants', '4-59/5 * * * *', 'select public.cron_finance_invariants()');
  perform cron.schedule('booking-release-stale', '4-59/5 * * * *', 'select public.fn_booking_release_stale()');

  /* 4. One day of run log. */
  perform cron.schedule('cron-run-log-trim', '40 0 * * *',
    $cron$select public.cron_trim_run_log(interval '1 day')$cron$);
end
$do$;
