-- Manual rollback for 20270386000400_merchant_dashboard_reads_once.sql.
--
-- This file lives outside supabase/migrations because it must never be
-- applied automatically. It puts merchant_setup_progress_v back as
-- 20260101019000 defined it and fn_partner_home as 20260101019300 defined
-- it (md5 0681aed5). It deletes no data.

begin;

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
    select public.fn_merchant_readiness(m.id) as readiness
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
  'The seven steps as the dashboard draws them, mapped from the six existing readiness checks. Computed from the records each step is about, so it cannot tell a merchant to do something already done.';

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

  select * into m from public.merchant mm
   where authz.is_merchant_member(mm.id)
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

  select * into h from public.host hh
   where authz.is_host_member(hh.id)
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
  'Where this account belongs. Unfinished merchants and riders now land on their own dashboard in its setup state rather than back on an application form — every partner on production sat under the readiness line, so every one of them bounced.';

commit;
