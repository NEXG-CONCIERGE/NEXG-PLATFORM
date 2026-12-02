-- The merchant dashboard's set-up steps and the partner home check do their
-- work once (database slowdowns of 1-2 Dec 2026; the dashboard reads the
-- release gate saw time out at 11:10, 11:15, 11:42 and 12:15 UTC on 2 Dec).
--
-- 1. merchant_setup_progress_v called public.fn_merchant_readiness about
--    eight times per merchant instead of once. Its LATERAL subquery
--    (select fn_merchant_readiness(m.id) as readiness) is simple enough for
--    the planner to fold into the query, and folding copies the function
--    call into every column that reads readiness (readiness itself, the two
--    halves of step_profile, step_hours, step_catalogue, step_documents and
--    step_payout, and again where done_count, next_step and can_go_live read
--    those steps). Measured on production for one live merchant (read-only,
--    as the table owner): 18.3-18.6 ms a read warm, 94 ms on a new
--    connection; with the subquery fenced by OFFSET 0, which stops the
--    folding, 1.6-2.1 ms, and the row is identical. The dashboard reads this
--    view on every visit (select=*). pg_stat_statements: 613 ms mean, 5 s
--    max on production, much of it in the stalls.
--    The view is otherwise 20260101019000's, unchanged: same columns, same
--    rows, still security_invoker.
-- 2. fn_partner_home (every portal sign-in and dashboard: 998 calls, the
--    largest total time of the merchant reads) found the account's business
--    with authz.is_merchant_member(mm.id) evaluated on every merchant row,
--    and its host the same way on every host. It now looks the account's own
--    memberships up directly, with the same test the two helpers make.
--    Measured: 1.3-1.6 ms for the per-row scan of today's 54 merchants
--    against 0.3 ms, and the per-row cost grows with every business that
--    joins. The function is otherwise 20260101019300's (md5 0681aed5, which
--    production runs).
--
-- Independent of 20270386000100-0300; any order.

-- 1. The set-up steps ------------------------------------------------------

create or replace view public.merchant_setup_progress_v
with (security_invoker = true) as
with per_merchant as (
  select
    m.id as merchant_id,
    m.trading_name,
    m.status::text as status,
    m.submitted_at,
    m.went_live_at,
    coalesce(r.readiness, '{}'::jsonb) as readiness,

    /* 1 — who they are and where. */
    (coalesce((r.readiness ->> 'business_basics')::boolean, false)
      and coalesce((r.readiness ->> 'location')::boolean, false)) as step_profile,

    /* 2 — when they are open. */
    coalesce((r.readiness ->> 'hours_prep')::boolean, false) as step_hours,

    /*
     * 3 — somebody other than the owner, or a registered counter
     * device. There is no device table yet, so this reads the
     * only half that exists: a second person on the account.
     * Reporting it as done because we cannot see the other half
     * would be worse than reporting it honestly incomplete.
     */
    (select count(*) > 1 from public.merchant_user mu
      where mu.merchant_id = m.id) as step_team,

    /* 4 — something a guest can order. */
    coalesce((r.readiness ->> 'first_items')::boolean, false) as step_catalogue,

    /* 5 — the paperwork the category requires. */
    coalesce((r.readiness ->> 'documents')::boolean, false) as step_documents,

    /* 6 — somewhere to send the money. */
    coalesce((r.readiness ->> 'payout')::boolean, false) as step_payout,

    /* 7 — only a person at NexG can finish this one. */
    (m.went_live_at is not null) as step_live
  from public.merchant m
  left join lateral (
    /* OFFSET 0 keeps this a separate step, so readiness is worked out once
       per merchant instead of once for every column that reads it. */
    select public.fn_merchant_readiness(m.id) as readiness
    offset 0
  ) r on true
)
select
  p.*,
  (p.step_profile::int + p.step_hours::int + p.step_team::int
   + p.step_catalogue::int + p.step_documents::int
   + p.step_payout::int + p.step_live::int) as done_count,
  7 as of_count,
  /*
   * Step 7 is not offered until 5 and 6 are done, which is what
   * the design's "Available after 5 & 6" says. Pointing somebody
   * at a step they cannot start is how a checklist loses trust.
   */
  case
    when not p.step_profile then 1
    when not p.step_hours then 2
    when not p.step_team then 3
    when not p.step_catalogue then 4
    when not p.step_documents then 5
    when not p.step_payout then 6
    when not p.step_live then 7
  end as next_step,
  (p.step_documents and p.step_payout) as can_go_live,
  p.status = 'live' as is_live
from per_merchant p;

comment on view public.merchant_setup_progress_v is
  'The seven steps as the dashboard draws them, mapped from the six existing readiness checks. Computed from the records each step is about, so it cannot tell a merchant to do something already done. Readiness is worked out once per merchant (20270386000400).';

-- 2. Where a partner account belongs -----------------------------------------

create or replace function public.fn_partner_home()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  m public.merchant;
  r public.rider;
  h public.host;
  v_pct integer;
  v_done integer;
begin
  if v_uid is null then
    return jsonb_build_object('kind', 'anonymous', 'home', '/sign-in');
  end if;

  if exists (select 1 from public.staff_user su
              where su.user_id = v_uid and su.status = 'active') then
    return jsonb_build_object('kind', 'staff', 'home', '/',
      'note', 'Staff work in the admin console, not here.');
  end if;

  /* The account's own businesses, found through its memberships: the same
     test as authz.is_merchant_member (a membership row for this sign-in on a
     business that is not deleted), without calling it once for every
     business on the platform (2 Dec 2026). */
  select * into m from public.merchant mm
   where mm.deleted_at is null
     and exists (select 1 from public.merchant_user mu
                  where mu.merchant_id = mm.id and mu.user_id = v_uid)
   order by mm.updated_at desc limit 1;

  if m.id is not null then
    v_pct := coalesce((public.fn_merchant_readiness(m.id) ->> 'pct')::int, 0);
    return jsonb_build_object(
      'kind', 'merchant', 'id', m.id,
      'name', coalesce(m.trading_name, m.legal_name),
      'status', m.status, 'pct', v_pct,
      'submitted', m.submitted_at is not null,
      /* Kept in the payload because the dashboard still reads it
         to decide which of its two states to draw. It no longer
         decides whether they may arrive at all. */
      'ready', m.submitted_at is not null or v_pct >= 80,
      'home', '/merchant');
  end if;

  select * into r from public.rider rr where rr.user_id = v_uid
   order by rr.updated_at desc limit 1;

  if r.id is not null then
    v_pct := coalesce((public.fn_rider_readiness(r.id) ->> 'pct')::int, 0);
    return jsonb_build_object(
      'kind', 'rider', 'id', r.id,
      'name', nullif(trim(coalesce(r.first_name, '') || ' ' || coalesce(r.last_name, '')), ''),
      'status', r.status, 'pct', v_pct,
      'submitted', r.submitted_at is not null,
      'ready', r.submitted_at is not null or v_pct >= 80,
      'home', '/rider');
  end if;

  /* The same test as authz.is_host_member, through the account's own
     memberships rather than once for every host. */
  select * into h from public.host hh
   where exists (select 1 from public.host_user hu
                  where hu.host_id = hh.id and hu.user_id = v_uid and hu.units is null)
   order by hh.updated_at desc limit 1;

  if h.id is not null then
    select done_count into v_done
      from public.host_setup_progress_v where host_id = h.id;
    return jsonb_build_object(
      'kind', 'host', 'id', h.id,
      'name', h.display_name,
      'status', h.status,
      'pct', round(coalesce(v_done, 0) * 100.0 / 5),
      'submitted', h.submitted_at is not null,
      'ready', true,
      'home', '/host');
  end if;

  /* No partner record at all — the application forms are still
     the right destination for somebody who has not applied. */
  return jsonb_build_object('kind', 'guest', 'home', '/');
end;
$$;

grant execute on function public.fn_partner_home() to authenticated, anon;

comment on function public.fn_partner_home is
  'Where this account belongs. Unfinished merchants and riders now land on their own dashboard in its setup state rather than back on an application form — every partner on production sat under the readiness line, so every one of them bounced. Finds the account''s business through its own memberships (20270386000400).';
