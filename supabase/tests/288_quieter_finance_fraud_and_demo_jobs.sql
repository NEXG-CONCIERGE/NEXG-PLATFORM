-- Finance projections every 10 minutes, fraud checks every 15, projections
-- flagged as stale only after 25 minutes, and a review rider demo that returns
-- at once when there is nothing to do (20270386000300).

begin;
create extension if not exists pgtap with schema extensions;
select plan(7);

select is(
  (select schedule::text from cron.job where jobname = 'finance-projections'),
  '1-59/10 * * * *',
  'Finance projections rebuild every 10 minutes.');

select is(
  (select schedule::text from cron.job where jobname = 'fraud-checks'),
  '3-59/15 * * * *',
  'Fraud checks run every 15 minutes.');

select results_eq(
  $$ select name, stale_after from public.fin_projection
      where name in ('kpi_daily', 'money_flow', 'revenue_line', 'party_owed', 'decision', 'calendar')
      order by name $$,
  $$ values ('calendar', interval '1 hour'), ('decision', interval '25 minutes'),
            ('kpi_daily', interval '25 minutes'), ('money_flow', interval '25 minutes'),
            ('party_owed', interval '25 minutes'), ('revenue_line', interval '25 minutes') $$,
  'A projection is flagged after 25 minutes without a rebuild (the calendar keeps its hour).');

-- The last rebuild was 11 minutes ago, as it will be before each 10-minute run.
update public.fin_projection set as_of = now() - interval '11 minutes';
select lives_ok($$ select public.fn_fin_rebuild() $$, 'A rebuild runs.');
select is(
  (select count(*)::int from public.fin_decision where id like 'stale:%'),
  0,
  'A rebuild 11 minutes after the last one flags no projection as stopped.');

select ok(
  (select strpos(d, 'return jsonb_build_object(''ok'', true, ''offered'', 0, ''ended'', 0, ''moved'', 0)')
          between 1 and strpos(d, 'Unfinished for 45 minutes')
     from pg_get_functiondef('public.cron_review_rider_demo()'::regprocedure) d),
  'The review rider demo checks for work before any of its steps.');

select case
  when exists (select 1 from public.rider where is_review)
    or exists (select 1 from dispatch.review_demo)
  then skip('This database has a review rider or a demo, so the early return is not reached.', 1)
  else is(public.cron_review_rider_demo(),
          '{"ok": true, "ended": 0, "moved": 0, "offered": 0}'::jsonb,
          'With no review rider and no demo it returns at once, having done nothing.')
end;

select * from finish();
rollback;
