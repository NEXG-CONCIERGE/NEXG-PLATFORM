-- Every rider workflow for the store reviewers (owner, 30 Nov 2026: "Yes,
-- build all"; "review is just I ... come online, then I get rides, then I
-- can simulate moving to them and all workflows after").
--
-- Builds on 20270357000100 (the review rider and its demo deliveries).
--
-- Deliveries
-- 1. Near the reviewer. Each demo is picked up at the demo shop (NexG Demo
--    Kitchen, made by scripts/review-rider.sh; hidden from Explore, a test
--    tenant), whose branch is moved to about 600 m from where the review
--    rider's phone last reported, and dropped about 1.3 km beyond. So a
--    reviewer anywhere in the world sees a ride near them and can ride to it
--    or tap through. No recent position: the shop stays where it was.
-- 2. One situation per demo, in turn, written on the delivery card:
--      code         the customer gives a code (printed on the card) at the door
--      not_ready    the shop is still preparing; it is ready two minutes after
--                   the rider arrives ("Order isn't ready", "Report a long wait")
--      pickup_code  the rider shows their pickup code; the shop enters it 30
--                   seconds after the rider arrives
--      photo        left with the askari, with a photo
--      cant_deliver the customer does not answer; "Can't deliver it?" is
--                   approved by itself 45 seconds later, as live operations
--                   would
--    (Cash on delivery was removed from NexG, 20270301000100, so it is not one.)
--
-- The account
-- 3. Earnings and early payout: the review rider's Earnings read its demo pay
--    (test pay, which is hidden everywhere else). Asking for an early payout
--    answers as a real request would, but nothing is saved, sent to Finance
--    or paid. Demo pay needs a current rider rate card, as real pay does.
-- 4. A support ticket from a review account is marked "[App review]" so the
--    support desk can tell.
-- 5. The review accounts cannot change their phone number: the change texts a
--    code, and their numbers are made up.
-- 6. The applicant: a second review login part-way through applying, to walk
--    the sign-up screens. An application goes back to the start 30 minutes
--    after its last submit or upload, its documents set aside, so the next
--    reviewer can walk it again. It is never approved.
--
-- Real riders, shops, customers and money are untouched: every branch here is
-- for rider.is_review accounts or dispatch.review_demo orders only.
--
-- Rollback: re-run cron_review_rider_demo from 20270357000100, and
-- rpc_rider_payout_overview and rpc_rider_payout_request from
-- 20270310000100; drop the triggers review_rider_phone_change_blocked and
-- support_ticket_marks_app_review with their functions; drop column
-- dispatch.review_demo.scenario; recreate rider_one_review_per_city without
-- the status condition.

-- ═══════════════════════════════════════════════ the applicant is a review account too

drop index if exists public.rider_one_review_per_city;
create unique index rider_one_review_per_city on public.rider (city_id)
  where is_review and status = 'active';

-- ═══════════════════════════════════════════════ 1-2. situations

alter table dispatch.review_demo add column if not exists scenario text not null default 'photo'
  check (scenario in ('code', 'not_ready', 'pickup_code', 'photo', 'cant_deliver'));

-- The demo shop: made by scripts/review-rider.sh with this fixed id.
create or replace function dispatch.fn_review_demo_shop()
returns uuid
language sql
immutable
set search_path = ''
as $$ select 'a7a7a7a7-1111-4000-8000-000000000001'::uuid $$;

create or replace function public.cron_review_rider_demo()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  r public.rider;
  d record;
  v_stale uuid[];
  v_old uuid;
  v_shop record;
  v_guest uuid := 'a7a7a7a7-5555-4000-8000-000000000001';
  v_order uuid;
  v_ref text;
  v_pickup extensions.geography;
  v_dropoff extensions.geography;
  v_lat double precision;
  v_lng double precision;
  v_job uuid;
  v_scenario text;
  v_code text;
  v_note text;
  v_offered integer := 0;
  v_ended integer := 0;
  v_moved integer := 0;
begin
  -- Unfinished for 45 minutes: end it, so the next sign-in starts clean.
  for v_old in
    select dm.order_id from dispatch.review_demo dm
      join public.order o on o.id = dm.order_id
     where dm.created_at < now() - interval '45 minutes'
       and o.stage not in ('delivered', 'cancelled', 'refunded')
  loop
    perform dispatch.fn_review_demo_cancel(v_old, 'Left unfinished for 45 minutes.');
    v_ended := v_ended + 1;
  end loop;

  -- The other side of each situation: the shop, live operations.
  for d in
    select dm.order_id, dm.scenario, o.stage, o.reference, o.rider_id, o.city_id, j.at_pickup_at, dm.created_at
      from dispatch.review_demo dm
      join public.order o on o.id = dm.order_id
      left join dispatch.job j on j.order_id = o.id and j.state in ('assigned', 'manual_assigned')
                                and j.ended_at is null
     where o.stage not in ('delivered', 'cancelled', 'refunded')
  loop
    if d.scenario = 'not_ready' and d.stage = 'preparing'
       and (d.at_pickup_at < now() - interval '2 minutes' or d.created_at < now() - interval '8 minutes') then
      update public.order set stage = 'ready', ready_at = now() where id = d.order_id;
      insert into public.order_event (order_id, kind, title, actor_type, actor_label)
      values (d.order_id, 'ready', 'Ready for the rider', 'system', 'Demo shop');
      v_moved := v_moved + 1;
    end if;

    if d.scenario = 'pickup_code' and d.stage = 'ready' and d.at_pickup_at < now() - interval '30 seconds'
       and exists (select 1 from public.order_shop_code c
                    where c.order_id = d.order_id and c.kind = 'pickup' and c.used_at is null) then
      /* What rpc_merchant_handover_code_enter does when the shop enters the code. */
      update public.order_shop_code set used_at = now(), attempts = attempts + 1
       where order_id = d.order_id and kind = 'pickup';
      update public.order set stage = 'picked_up', picked_up_at = now() where id = d.order_id;
      insert into public.order_event (order_id, kind, title, detail, payload, actor_type, actor_label)
      values (d.order_id, 'picked_up', 'Picked up by your rider', 'The shop checked the rider''s code',
              jsonb_build_object('proof', 'shop_code'), 'system', 'Demo shop');
      v_moved := v_moved + 1;
    end if;

    /* A disposal request on a demo: approved, as rpc_dispatch_disposal_decide would. */
    if exists (select 1 from public.order_disposal x
                where x.order_id = d.order_id and x.status = 'pending'
                  and x.requested_at < now() - interval '45 seconds') then
      update public.order_disposal
         set status = 'approved', decided_at = now(),
             decision_note = 'Demo: approved by live operations.'
       where order_id = d.order_id and status = 'pending';
      update public.order
         set stage = 'cancelled', cancelled_at = now(), cancel_reason_code = 'disposed_undeliverable',
             cancel_note = 'Demo: could not be delivered.'
       where id = d.order_id;
      update dispatch.job set state = 'completed', ended_at = now(), end_reason = 'disposed'
       where order_id = d.order_id and state not in ('cancelled', 'completed');
      insert into public.order_event (order_id, kind, title, detail, actor_type, actor_label)
      values (d.order_id, 'disposed', 'Could not be delivered', 'Demo: approved by live operations.',
              'system', 'Review rider demo');
      perform public.fn_rider_write_earning(d.rider_id, d.order_id, true);
      v_moved := v_moved + 1;
    end if;
  end loop;

  -- A declined demo never leaves the review rider waiting out a cooldown.
  update public.rider set cooldown_until = null, cooldown_reason = null
   where is_review and cooldown_until is not null;

  -- The applicant goes back to the start 30 minutes after it last submitted
  -- or uploaded, its documents set aside too, so the next reviewer uploads
  -- afresh. Documents first: setting one aside recomputes the status, which
  -- the second update then puts back to applied.
  select coalesce(array_agg(x.id), '{}') into v_stale
    from public.rider x
   where x.is_review and x.status in ('documents_pending', 'under_review')
     and greatest(x.submitted_at,
                  (select max(dd.created_at) from public.document dd
                    where dd.owner_type = 'rider' and dd.owner_id = x.id))
         < now() - interval '30 minutes';
  update public.document
     set superseded_at = now()
   where owner_type = 'rider' and owner_id = any (v_stale) and superseded_at is null;
  update public.rider
     set status = 'applied', submitted_at = null
   where id = any (v_stale);

  for r in
    select * from public.rider x
     where x.is_review and x.status = 'active' and x.offboarded_at is null
       and x.presence = 'online'
       and not exists (select 1 from dispatch.job j
                        where j.assigned_rider_id = x.id
                          and j.state in ('assigned', 'manual_assigned') and j.ended_at is null)
       and not exists (select 1 from dispatch.review_demo dm
                        join dispatch.job j on j.order_id = dm.order_id
                       where dm.rider_id = x.id and j.state = 'offering')
       and not exists (select 1 from dispatch.review_demo dm
                        where dm.rider_id = x.id and dm.created_at > now() - interval '30 seconds')
     for update of x skip locked
  loop
    /* The demo shop first; else a review shop in the rider's city, a food shop first. */
    select m.id as merchant_id, coalesce(m.trading_name, m.legal_name) as name,
           b.id as branch_id, b.latitude, b.longitude, b.zone_id
      into v_shop
      from public.merchant m
      join lateral (select * from public.merchant_branch mb
                     where mb.merchant_id = m.id
                       and mb.latitude is not null and mb.longitude is not null
                     order by mb.is_primary desc, mb.id limit 1) b on true
     where m.accepts_test_payments and (m.city_id = r.city_id or m.id = dispatch.fn_review_demo_shop())
     order by (m.id = dispatch.fn_review_demo_shop()) desc,
              (m.category::text in ('restaurant', 'restaurants_food')) desc, m.id
     limit 1;
    continue when v_shop.merchant_id is null;

    /* Near the reviewer: about 600 m from where the phone last reported. */
    v_lat := v_shop.latitude;
    v_lng := v_shop.longitude;
    if v_shop.merchant_id = dispatch.fn_review_demo_shop()
       and r.last_location is not null and r.last_location_at > now() - interval '30 minutes' then
      v_lat := extensions.st_y(r.last_location::extensions.geometry) + 0.004;
      v_lng := extensions.st_x(r.last_location::extensions.geometry) + 0.004;
      update public.merchant_branch set latitude = v_lat, longitude = v_lng, zone_id = null
       where id = v_shop.branch_id;
      v_shop.zone_id := null;
    end if;

    insert into public.guest (id, name)
    values (v_guest, 'Demo customer')
    on conflict (id) do nothing;

    v_pickup := extensions.st_setsrid(extensions.st_makepoint(v_lng, v_lat), 4326)::extensions.geography;
    v_dropoff := extensions.st_setsrid(
      extensions.st_makepoint(v_lng + 0.008, v_lat + 0.009), 4326)::extensions.geography;

    v_scenario := (array['code', 'not_ready', 'pickup_code', 'photo', 'cant_deliver'])
      [(select count(*) from dispatch.review_demo dm where dm.rider_id = r.id) % 5 + 1];
    v_code := lpad((floor(random() * 10000))::int::text, 4, '0');
    v_note := case v_scenario
      when 'code' then 'Demo: hand it to the customer. Their code is ' || v_code || '.'
      when 'not_ready' then 'Demo: the shop is still preparing it. Report the wait; it is ready 2 minutes after you arrive.'
      when 'pickup_code' then 'Demo: show the shop your pickup code. They enter it 30 seconds after you arrive.'
      when 'photo' then 'Demo: leave it with the askari and take a photo.'
      else 'Demo: the customer does not answer. Try calling, then use "Can''t deliver it?".' end;

    v_order := gen_random_uuid();
    v_ref := 'RVW-' || upper(substr(md5(v_order::text), 1, 8));

    insert into public.order (id, reference, guest_id, merchant_id, branch_id, city_id, zone_id,
      channel, dropoff_label, dropoff_note, dropoff_point, stage, confirmed_at, ready_at,
      payment_method, payment_status, subtotal_cents, delivery_fee_cents, total_cents, currency)
    values (v_order, v_ref, v_guest, v_shop.merchant_id, v_shop.branch_id, r.city_id, v_shop.zone_id,
      'web', 'Demo customer · ' || replace(v_scenario, '_', ' '), v_note, v_dropoff,
      case when v_scenario = 'not_ready' then 'preparing' else 'ready' end::public.order_stage,
      now(), case when v_scenario = 'not_ready' then null else now() end,
      'card', 'paid', 120000, 20000, 140000, 'KES');
    insert into public.order_item (order_id, name, quantity, unit_price_cents, line_total_cents)
    values (v_order, 'Demo order', 1, 120000, 120000);
    insert into public.payment (reference, intent, order_id, city_id, amount_cents, currency, created_via,
      provider, provider_ref, is_test, state, paid_at)
    values ('NXP-' || v_ref, 'order', v_order, r.city_id, 140000, 'KES', 'guest_checkout',
      'paystack', v_ref, true, 'paid', now());
    insert into dispatch.review_demo (order_id, rider_id, scenario) values (v_order, r.id, v_scenario);

    /* The customer's code, already shown to them, so the app asks the rider for it. */
    if v_scenario = 'code' then
      insert into public.order_handoff_code (order_id, code, shown_at) values (v_order, v_code, now())
      on conflict (order_id) do update set code = excluded.code, shown_at = excluded.shown_at;
    end if;

    insert into dispatch.job (order_id, city_id, zone_id, pickup_point, dropoff_point,
      pickup_label, dropoff_label, distance_km, state, round, radius_km)
    values (v_order, r.city_id, v_shop.zone_id, v_pickup, v_dropoff,
      v_shop.name, 'Demo customer · ' || replace(v_scenario, '_', ' '),
      round((extensions.st_distance(v_pickup, v_dropoff) / 1000.0)::numeric, 2),
      'offering', 1, 3)
    returning id into v_job;

    insert into dispatch.offer (job_id, round, rank, rider_id, distance_km, eta_min,
      expires_at, outcome, direct, note)
    values (v_job, 1, 1, r.id,
      case when r.last_location is not null
           then round((extensions.st_distance(r.last_location, v_pickup) / 1000.0)::numeric, 2) end,
      4, now() + interval '10 minutes', 'pending', true, 'Review demo delivery · ' || v_scenario);

    insert into public.order_event (order_id, kind, title, actor_type, actor_label)
    values (v_order, case when v_scenario = 'not_ready' then 'preparing' else 'ready' end,
            case when v_scenario = 'not_ready' then 'Being prepared' else 'Ready for the rider' end,
            'system', 'Review rider demo');

    perform audit.log('system'::public.actor_type, 'orders', 'order.review_demo_offered',
      p_target_type => 'order', p_target_id => v_order, p_target_label => v_ref,
      p_city_id => r.city_id,
      p_after => jsonb_build_object('rider_id', r.id, 'job_id', v_job, 'scenario', v_scenario));
    v_offered := v_offered + 1;
  end loop;

  return jsonb_build_object('ok', true, 'offered', v_offered, 'ended', v_ended, 'moved', v_moved);
end;
$$;

comment on function public.cron_review_rider_demo() is
  'Every 15 s: offers the online review rider a demo delivery near them, one situation in turn, plays the shop and live operations for it, and ends demos left for 45 minutes (20270357000100, 20270357000200).';
revoke execute on function public.cron_review_rider_demo() from public, anon, authenticated;
grant execute on function public.cron_review_rider_demo() to service_role;

-- ═══════════════════════════════════════════════ 3. earnings and early payout

-- The review rider's demo pay: test pay from the last 7 days.
create or replace function public.fn_review_rider_demo_pay(p_rider_id uuid)
returns bigint
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(e.total_kes), 0)::bigint from public.rider_earning e
   where e.rider_id = p_rider_id and e.is_test and e.earned_at > now() - interval '7 days'
$$;
revoke execute on function public.fn_review_rider_demo_pay(uuid) from public, anon, authenticated;

-- rpc_rider_payout_overview: 20270310000100; the review rider reads its demo pay.
create or replace function public.rpc_rider_payout_overview()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  r public.rider;
  v_min integer := coalesce(settings.fn_int('payments.rider_early_payout_min_kes'), 100)::int;
  v_rules jsonb;
  v_mode text;
  v_result jsonb;
begin
  select * into r from public.rider
   where user_id = (select auth.uid()) and offboarded_at is null
   order by updated_at desc limit 1;
  if r.id is null then
    raise exception 'No rider account on this login.' using errcode = '42501';
  end if;
  v_rules := public.fn_rider_payout_rules(r.city_id);
  v_mode := public.fn_rider_payout_mode(r.id);

  v_result := public.fn_rider_unpaid(r.id) || jsonb_build_object(
    'contractVersion', '1',
    'currency', 'KES',
    'payoutPhone', r.payout_msisdn,
    'payoutPhoneChangedAt', r.payout_msisdn_changed_at,
    'minimumKes', v_min,
    'earlyCashout', public.fn_rider_early_cashout_on(r.city_id),
    'schedule', case when v_mode = 'run' then 'weekly' else v_mode end,
    'payoutRules', jsonb_build_object(
      'mode', v_mode,
      'weekday', v_rules->'weekday',
      'monthlyDay', v_rules->'monthlyDay',
      'payHour', v_rules->'payHour',
      'holdHours', v_rules->'holdHours',
      'feePaidBy', v_rules->'feePaidBy',
      'feeKes', v_rules->'feeKes',
      'payoutMinimumKes', v_rules->'minimumKes',
      'nextPayoutAt', case when v_mode in ('daily', 'weekly', 'monthly')
                           then public.fn_rider_payout_next(v_rules, now()) end),
    'payouts', coalesce((select jsonb_agg(jsonb_build_object(
        'id', p.id, 'state', p.state, 'mode', p.mode, 'grossKes', round(p.gross_cents / 100.0),
        'cashNettedKes', round(p.cash_netted_cents / 100.0), 'feeKes', round(p.fee_cents / 100.0),
        'feePaidBy', p.fee_paid_by, 'netKes', round(p.net_cents / 100.0),
        'holdReason', p.hold_reason, 'failureReason', p.failure_reason,
        'createdAt', p.created_at, 'paidAt', p.paid_at, 'phone', p.destination)
        order by p.created_at desc)
      from (select * from public.rider_payout
             where rider_id = r.id and is_test = r.accepts_test_payouts
             order by created_at desc limit 20) p), '[]'::jsonb),
    'requests', coalesce((select jsonb_agg(jsonb_build_object(
        'id', q.id, 'amountKes', q.amount_kes, 'status', q.status, 'reason', q.reason,
        'requestedAt', q.requested_at, 'decidedAt', q.decided_at, 'note', q.decision_note,
        'paidAt', q.paid_at, 'providerRef', q.provider_ref, 'phone', q.payout_msisdn)
        order by q.requested_at desc)
      from (select * from public.rider_payout_request
             where rider_id = r.id order by requested_at desc limit 20) q), '[]'::jsonb),
    'weekly', coalesce((select jsonb_agg(jsonb_build_object(
        'id', l.id, 'periodStart', run.period_start, 'periodEnd', run.period_end,
        'netKes', l.net_pay_kes, 'status', l.status::text, 'paidAt', l.paid_at,
        'providerRef', l.provider_ref, 'failureReason', l.failure_reason)
        order by run.period_end desc)
      from (select * from public.rider_settlement_line where rider_id = r.id) l
      join public.rider_settlement_run run on run.id = l.run_id), '[]'::jsonb));

  /* The review rider (20270357000200): its demo pay, which is test pay. */
  if r.is_review then
    v_result := v_result || jsonb_build_object(
      'earnedKes', public.fn_review_rider_demo_pay(r.id),
      'availableKes', public.fn_review_rider_demo_pay(r.id),
      'cashHeldKes', 0, 'openRequestsKes', 0, 'demo', true);
  end if;
  return v_result;
end;
$$;
revoke execute on function public.rpc_rider_payout_overview() from public, anon;
grant execute on function public.rpc_rider_payout_overview() to authenticated;

-- rpc_rider_payout_request: 20270310000100; the review rider gets a demo
-- answer, and nothing is saved, sent to Finance or paid.
create or replace function public.rpc_rider_payout_request(p_amount_kes bigint, p_reason text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  r public.rider;
  v_unpaid jsonb;
  v_min integer := coalesce(settings.fn_int('payments.rider_early_payout_min_kes'), 100)::int;
  v_id uuid;
  v_available bigint;
begin
  select * into r from public.rider
   where user_id = (select auth.uid()) and offboarded_at is null
     and coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) = false
   order by updated_at desc limit 1
   for update;
  if r.id is null then
    raise exception 'No rider account on this login.' using errcode = '42501';
  end if;

  /* The review rider (20270357000200): a demo answer, nothing saved or paid. */
  if r.is_review then
    v_available := public.fn_review_rider_demo_pay(r.id);
    if p_amount_kes is null or p_amount_kes < v_min then
      raise exception 'The least you can ask for is KES %.', v_min using errcode = 'check_violation', hint = 'below_minimum';
    end if;
    if p_amount_kes > v_available then
      raise exception 'You can ask for up to KES % now.', v_available
        using errcode = 'check_violation', hint = 'above_available';
    end if;
    return jsonb_build_object('ok', true, 'requestId', null, 'status', 'pending',
      'amountKes', p_amount_kes, 'phone', r.payout_msisdn, 'demo', true,
      'message', 'Demo account: a real rider''s request goes to finance here. Nothing is sent or paid.');
  end if;

  if not public.fn_rider_early_cashout_on(r.city_id) then
    raise exception 'Early payouts are not open right now. You are paid in the next payout run.'
      using errcode = 'check_violation', hint = 'early_cashout_off';
  end if;
  if r.status <> 'active' then
    raise exception 'Early payouts open once your account is active.' using errcode = 'check_violation';
  end if;
  if r.payout_msisdn is null then
    raise exception 'Add your M-Pesa number first.' using errcode = 'check_violation', hint = 'no_payout_phone';
  end if;
  if r.payout_msisdn_changed_at is not null and r.payout_msisdn_changed_at > now() - interval '24 hours' then
    raise exception 'Your M-Pesa number changed less than a day ago. Early payouts open again 24 hours after the change.'
      using errcode = 'check_violation', hint = 'payout_phone_recent';
  end if;
  if exists (select 1 from public.rider_payout_request q
              where q.rider_id = r.id and q.status in ('pending', 'approved')) then
    raise exception 'You already have a request waiting.' using errcode = 'check_violation', hint = 'request_open';
  end if;
  if exists (select 1 from public.rider_payout o
              where o.rider_id = r.id and o.state in ('held', 'sending')) then
    raise exception 'A payout to you is on its way. You can ask again once it is paid.'
      using errcode = 'check_violation', hint = 'payout_open';
  end if;
  if p_amount_kes is null or p_amount_kes < v_min then
    raise exception 'The least you can ask for is KES %.', v_min using errcode = 'check_violation', hint = 'below_minimum';
  end if;

  v_unpaid := public.fn_rider_unpaid(r.id);
  v_available := (v_unpaid ->> 'availableKes')::bigint;
  if public.fn_rider_payout_mode(r.id) <> 'run' then
    v_available := least(v_available, greatest(floor(public.fn_rider_payout_owed(r.id) / 100.0)::bigint, 0));
  end if;
  if p_amount_kes > v_available then
    raise exception 'You can ask for up to KES % now.', v_available
      using errcode = 'check_violation', hint = 'above_available';
  end if;

  insert into public.rider_payout_request (rider_id, amount_kes, reason, payout_msisdn)
  values (r.id, p_amount_kes, left(nullif(trim(coalesce(p_reason, '')), ''), 300), r.payout_msisdn)
  returning id into v_id;

  perform audit.log('rider'::public.actor_type, 'riders', 'rider.early_payout_requested',
    p_actor_id => r.id, p_target_type => 'rider', p_target_id => r.id, p_city_id => r.city_id,
    p_after => jsonb_build_object('amount_kes', p_amount_kes, 'request_id', v_id));

  return jsonb_build_object('ok', true, 'requestId', v_id, 'status', 'pending',
    'amountKes', p_amount_kes, 'phone', r.payout_msisdn,
    'message', 'Sent to finance. You will see it here when they answer.');
end;
$$;
revoke execute on function public.rpc_rider_payout_request(bigint, text) from public, anon;
grant execute on function public.rpc_rider_payout_request(bigint, text) to authenticated;

-- ═══════════════════════════════════════════════ 4. tickets from review accounts

create or replace function public.tg_support_ticket_marks_app_review()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.user_id is not null
     and exists (select 1 from public.rider r where r.user_id = new.user_id and r.is_review) then
    new.full_name := '[App review] ' || coalesce(nullif(trim(new.full_name), ''), 'Review rider');
  end if;
  return new;
end;
$$;
revoke execute on function public.tg_support_ticket_marks_app_review() from public, anon, authenticated;

create trigger support_ticket_marks_app_review
  before insert on public.support_ticket
  for each row execute function public.tg_support_ticket_marks_app_review();

-- ═══════════════════════════════════════════════ 5. no phone change on review accounts

create or replace function public.tg_review_rider_phone_change_blocked()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if exists (select 1 from public.rider r where r.id = new.rider_id and r.is_review) then
    raise exception 'Phone numbers can''t be changed on the review account.'
      using errcode = 'check_violation', hint = 'review_account';
  end if;
  return new;
end;
$$;
revoke execute on function public.tg_review_rider_phone_change_blocked() from public, anon, authenticated;

create trigger review_rider_phone_change_blocked
  before insert on public.rider_phone_change
  for each row execute function public.tg_review_rider_phone_change_blocked();
