-- Faster, steadier sign-in (owner's ask, 30 Nov 2026).
--
-- 1. Keep the portals' server functions running. On Vercel Hobby a function
--    with no requests for about 10 minutes shuts down, and the next sign-in
--    waits 2-3 s for it to start. The GitHub keep-warm workflow requests the
--    sign-in pages every 5 minutes, but GitHub runs schedules late or not at
--    all (once in 10.5 h on 17 Nov). pg_cron is on time, so the same four
--    cheap requests now go from the database through pg_net every 4 minutes,
--    to the addresses in Vault secret keep_warm_urls (set by the gate in
--    production only).
--    They are prefetch requests (RSC + Next-Router-Prefetch): Next 14 answers
--    with the route tree alone and renders nothing. pg_net sends them in the
--    background, so the job itself takes milliseconds.
-- 2. dispatch-zone-health ran every minute and was the heaviest background
--    job (3.2 s on average, up to 42 s; 384 s of database time in two hours).
--    Rider coverage per zone does not change by the minute; every 5 minutes
--    is plenty and gives that time back to sign-ins.

create or replace function public.cron_keep_portals_warm()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_urls text;
  v_url text;
begin
  /* The addresses live in Vault, like the other workers' URLs, so local and
     CI databases (which have no such secret) never send anything. Production
     gets them from the gate: Vault secret keep_warm_urls, one URL per line. */
  select nullif(trim(decrypted_secret), '') into v_urls
    from vault.decrypted_secrets where name = 'keep_warm_urls';
  if v_urls is null then
    return;
  end if;

  for v_url in select trim(u) from regexp_split_to_table(v_urls, '\s+') u where trim(u) ~ '^https://'
  loop
    perform net.http_get(
      url => v_url,
      /* API routes answer a plain request at once; pages are asked the way
         Next prefetches them, which renders nothing. */
      headers => case when v_url ~ '/api/'
                      then jsonb_build_object('User-Agent', 'nexg-keep-warm')
                      else jsonb_build_object('RSC', '1', 'Next-Router-Prefetch', '1',
                                              'User-Agent', 'nexg-keep-warm') end,
      timeout_milliseconds => 30000);
  end loop;
exception when others then
  /* A warm-up that cannot be sent must never show as a failing job. */
  raise warning 'Keep-warm requests not sent: %', sqlerrm;
end;
$$;

revoke all on function public.cron_keep_portals_warm() from public, anon, authenticated;

select cron.schedule('keep-portals-warm', '*/4 * * * *', 'select public.cron_keep_portals_warm()');

-- cron.schedule with an existing name replaces that job's schedule and command.
select cron.schedule('dispatch-zone-health', '*/5 * * * *', 'select dispatch.cron_zone_health()')
where exists (select 1 from cron.job where jobname = 'dispatch-zone-health');
