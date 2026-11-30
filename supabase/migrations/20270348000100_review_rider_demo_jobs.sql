-- A review rider for the Rider app's store review (owner, 30 Nov 2026: "is
-- rider ready for review? ... fix what you must first").
--
-- Apple and Google review the NexG Rider app with a demo login. Live has no
-- active rider, and no order is ever sent to a review shop's rider
-- (20270340000100), so a reviewer signed in to the Rider app would wait for a
-- job forever. Now:
--
-- 1. rider.is_review marks the review rider (one per city; the login is made
--    by scripts/review-rider.sh, which holds no password). The rider search
--    (dispatch.fn_riders_now) leaves it out, so it is never offered a real
--    order, and live operations' rider list does not show it.
-- 2. public.cron_review_rider_demo(), every 15 seconds: while the review
--    rider is online with no job, it makes a demo delivery at a review shop
--    (a test tenant), paid with test keys, ready to collect, and offers it to
--    the review rider only. The reviewer accepts it in the app and walks every
--    step with the real functions: at the shop, picked up, arriving,
--    delivered (with a photo; the demo customer has no phone, so no code is
--    asked for). Declined or timed out: the demo is cancelled at once and a
--    new one is offered 30 seconds later. Left unfinished for 45 minutes: it
--    is cancelled, so the next sign-in starts clean.
-- 3. cron_review_shop_orders (20270343000100), which runs review shop orders
--    by itself, leaves these demo orders alone, so it never takes a step the
--    reviewer is about to take.
-- 4. public.fn_rider_write_earning marks the pay for a test-paid order
--    is_test, so it is never posted to the ledger or paid out.
--
-- Demo orders are at review shops, which only payment_reviewer accounts and
-- staff can see; their money is test money and stays off the ledger
-- (20270222000500). Real riders, shops and orders are untouched.
--
-- Rollback:
--   select cron.unschedule('review-rider-demo');
--   drop trigger review_demo_offer_answered on dispatch.offer;
--   drop function dispatch.tg_review_demo_offer_answered(), public.cron_review_rider_demo(),
--     dispatch.fn_review_demo_cancel(uuid, text);
--   re-run cron_review_shop_orders from 20270343000100, dispatch.fn_riders_now from
--   20270122900100 and public.fn_rider_write_earning from 20270115000400;
--   drop table dispatch.review_demo;
--   drop index public.rider_one_review_per_city;
--   alter table public.rider drop column is_review;

insert into audit.action_registry (action, module, default_severity, money, description) values
  ('dispatch.review_demo_offered', 'live_ops', 'info', false,
   'A demo delivery at a review shop was offered to the review rider'),
  ('dispatch.review_demo_cancelled', 'live_ops', 'info', false,
   'A review rider demo delivery was declined, timed out or left unfinished')
on conflict (action) do nothing;

-- ═══════════════════════════════════════════════ 1. the review rider

alter table public.rider add column if not exists is_review boolean not null default false;

comment on column public.rider.is_review is
  'The review rider for the Rider app''s store review (20270348000100): offered demo deliveries at review shops only, never a real order.';

create unique index if not exists rider_one_review_per_city on public.rider (city_id) where is_review;

-- dispatch.fn_riders_now: 20270122900100, without the review rider.
create or replace function dispatch.fn_riders_now(p_city_id uuid)
returns table (
  rider_id uuid,
  name text,
  phone text,
  vehicle text,
  plate_no text,
  presence text,
  presence_since timestamptz,
  point extensions.geography,
  last_seen_at timestamptz,
  zone_id uuid,
  zone_name text,
  current_order_reference text,
  cash_on_hand_cents bigint,
  cash_cap_cents bigint,
  offers_paused boolean,
  offers_paused_reason text,
  cooldown_until timestamptz,
  cooldown_reason text,
  alcohol_eligible boolean,
  large_items_eligible boolean,
  max_km integer,
  health_band text,
  top_decile boolean
)
language sql
stable
security definer
set search_path = ''
as $fn$
  select
    r.id,
    nullif(trim(coalesce(r.first_name, '') || ' ' || coalesce(r.last_name, '')), ''),
    r.phone,
    r.vehicle::text,
    r.plate_no,
    r.presence::text,
    r.presence_changed_at,
    r.last_location,
    coalesce(r.last_location_at, r.last_seen_at),
    z.id,
    z.name,
    r.current_order_reference,
    /* Shillings on the rider record, cents everywhere an order is
       involved. Converted here, once. */
    r.cash_on_hand * 100,
    coalesce(r.cash_cap, settings.fn_int('dispatch.rider_cash_cap', r.city_id)) * 100,
    not coalesce(r.can_receive_offers, true),
    r.offers_paused_reason,
    r.cooldown_until,
    r.cooldown_reason,
    coalesce(r.alcohol_eligible, false),
    coalesce(r.large_items_eligible, false),
    r.bike_max_km,
    r.health_band::text,
    coalesce(r.top_decile, false)
  from public.rider r
  left join lateral (
    select z.id, z.name
      from public.zone z
     where r.last_location is not null
       and z.city_id = r.city_id
       and extensions.st_intersects(z.polygon, r.last_location)
     order by z.active desc, extensions.st_area(z.polygon) asc, z.id
     limit 1
  ) z on true
  where r.city_id = p_city_id
    and r.status = 'active'
    and r.offboarded_at is null
    /* The review rider takes demo deliveries only (20270348000100). */
    and not r.is_review
$fn$;
comment on function dispatch.fn_riders_now(uuid) is
  'Every active rider in a city, right now, once each (in their smallest active zone), without the review rider. No caller check: internal to the dispatch round. People use fn_riders_live.';

revoke execute on function dispatch.fn_riders_now(uuid) from public, anon, authenticated;
grant execute on function dispatch.fn_riders_now(uuid) to service_role;

-- ═══════════════════════════════════════════════ 4. a test order's pay is test pay

-- public.fn_rider_write_earning: 20270115000400, with is_test set from the
-- order's payment. A test earning is not posted to the ledger
-- (tg_rider_earning_posts_to_ledger) and is left out of payouts and totals.
create or replace function public.fn_rider_write_earning(
  p_rider_id uuid, p_order_id uuid, p_cancelled boolean default false)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  o public.order;
  j dispatch.job;
  v_pay jsonb;
  v_cash bigint;
  v_test boolean;
begin
  select * into o from public.order where id = p_order_id;
  if exists (select 1 from public.rider_earning e
              where e.rider_id = p_rider_id and e.order_reference = o.reference) then
    return null;
  end if;
  select * into j from dispatch.job where order_id = o.id order by started_at desc limit 1;

  v_pay := public.fn_rider_trip_pay(o.city_id, j.distance_km,
    extract(epoch from (coalesce(o.picked_up_at, now()) - j.at_pickup_at)) / 60.0, p_cancelled);
  if v_pay is null then return null; end if;

  v_test := exists (select 1 from public.payment p where p.order_id = o.id and p.is_test);

  select coalesce(sum(ce.amount_kes), 0) into v_cash from public.cash_event ce
   where ce.rider_id = p_rider_id and ce.order_reference = o.reference and ce.kind = 'collected';

  insert into public.rider_earning (rider_id, order_reference, rate_card_id,
    base_kes, distance_kes, waiting_kes, total_kes, cash_collected_kes, is_test)
  values (p_rider_id, o.reference, (v_pay ->> 'rateCardId')::uuid,
    (v_pay ->> 'baseKes')::bigint, (v_pay ->> 'distanceKes')::bigint,
    (v_pay ->> 'waitingKes')::bigint, (v_pay ->> 'totalKes')::bigint, v_cash, v_test);

  perform audit.log('system'::public.actor_type, 'riders', 'rider.earning_written',
    p_target_type => 'rider', p_target_id => p_rider_id, p_target_label => o.reference,
    p_city_id => o.city_id, p_after => v_pay || jsonb_build_object('test', v_test));
  return v_pay;
end;
$$;
revoke execute on function public.fn_rider_write_earning(uuid, uuid, boolean) from public, anon, authenticated;

-- ═══════════════════════════════════════════════ 2. demo deliveries

create table dispatch.review_demo (
  order_id uuid primary key references public.order (id) on delete cascade,
  rider_id uuid not null references public.rider (id) on delete cascade,
  created_at timestamptz not null default now()
);

comment on table dispatch.review_demo is
  'Demo deliveries made for the review rider (20270348000100). Only the database writes it.';

alter table dispatch.review_demo enable row level security;
revoke all on dispatch.review_demo from public, anon, authenticated;

create index review_demo_rider_idx on dispatch.review_demo (rider_id, created_at desc);

-- Ends a demo: the job and the order are cancelled, with a reason on the
-- order's timeline. A delivered demo is left as it is.
create or replace function dispatch.fn_review_demo_cancel(p_order_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  o public.order;
begin
  select * into o from public.order where id = p_order_id for update;
  if o.id is null or o.stage in ('delivered', 'cancelled', 'refunded')
     or not exists (select 1 from dispatch.review_demo d where d.order_id = p_order_id) then
    return;
  end if;

  update dispatch.job
     set state = 'cancelled', ended_at = now(), end_reason = 'review_demo'
   where order_id = p_order_id and state not in ('cancelled', 'completed');
  update dispatch.offer set outcome = 'withdrawn', responded_at = now()
   where outcome = 'pending'
     and job_id in (select j.id from dispatch.job j where j.order_id = p_order_id);
  update public.order
     set stage = 'cancelled', cancelled_at = now(), cancel_reason_code = 'review_demo'
   where id = p_order_id;
  insert into public.order_event (order_id, kind, title, detail, actor_type, actor_label)
  values (p_order_id, 'cancelled', 'Demo delivery ended', p_reason, 'system', 'Review rider demo');

  perform audit.log('system'::public.actor_type, 'live_ops', 'dispatch.review_demo_cancelled',
    p_target_type => 'order', p_target_id => p_order_id, p_target_label => o.reference,
    p_city_id => o.city_id, p_reason => p_reason);
end;
$$;
revoke execute on function dispatch.fn_review_demo_cancel(uuid, text) from public, anon, authenticated, service_role;

-- A declined or timed-out demo offer ends the demo in the same transaction,
-- before the dispatch tick (dispatch.cron_advance) could start another round
-- for it and escalate it to live operations.
create or replace function dispatch.tg_review_demo_offer_answered()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_order uuid;
begin
  select d.order_id into v_order
    from dispatch.job j join dispatch.review_demo d on d.order_id = j.order_id
   where j.id = new.job_id;
  if v_order is not null then
    perform dispatch.fn_review_demo_cancel(v_order,
      case new.outcome when 'declined' then 'The review rider declined it.'
                       else 'The offer timed out.' end);
  end if;
  return null;
end;
$$;
revoke execute on function dispatch.tg_review_demo_offer_answered() from public, anon, authenticated;

create trigger review_demo_offer_answered
  after update of outcome on dispatch.offer
  for each row
  when (old.outcome = 'pending' and new.outcome in ('declined', 'timed_out'))
  execute function dispatch.tg_review_demo_offer_answered();

create or replace function public.cron_review_rider_demo()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  r public.rider;
  v_old uuid;
  v_shop record;
  v_guest uuid := 'a7a7a7a7-5555-4000-8000-000000000001';
  v_order uuid;
  v_ref text;
  v_pickup extensions.geography;
  v_dropoff extensions.geography;
  v_job uuid;
  v_window integer;
  v_offered integer := 0;
  v_ended integer := 0;
begin
  -- Unfinished for 45 minutes: end it, so the next sign-in starts clean.
  for v_old in
    select d.order_id from dispatch.review_demo d
      join public.order o on o.id = d.order_id
     where d.created_at < now() - interval '45 minutes'
       and o.stage not in ('delivered', 'cancelled', 'refunded')
  loop
    perform dispatch.fn_review_demo_cancel(v_old, 'Left unfinished for 45 minutes.');
    v_ended := v_ended + 1;
  end loop;

  -- A declined demo never leaves the review rider waiting out a cooldown.
  update public.rider set cooldown_until = null, cooldown_reason = null
   where is_review and cooldown_until is not null;

  for r in
    select * from public.rider x
     where x.is_review and x.status = 'active' and x.offboarded_at is null
       and x.presence = 'online'
       /* No job of its own, no demo on offer, none made in the last 30 seconds. */
       and not exists (select 1 from dispatch.job j
                        where j.assigned_rider_id = x.id
                          and j.state in ('assigned', 'manual_assigned') and j.ended_at is null)
       and not exists (select 1 from dispatch.review_demo d
                        join dispatch.job j on j.order_id = d.order_id
                       where d.rider_id = x.id and j.state = 'offering')
       and not exists (select 1 from dispatch.review_demo d
                        where d.rider_id = x.id and d.created_at > now() - interval '30 seconds')
     for update of x skip locked
  loop
    /* A review shop in the rider's city with a pin, a food shop first. */
    select m.id as merchant_id, coalesce(m.trading_name, m.legal_name) as name,
           b.id as branch_id, b.latitude, b.longitude, b.zone_id
      into v_shop
      from public.merchant m
      join lateral (select * from public.merchant_branch mb
                     where mb.merchant_id = m.id
                       and mb.latitude is not null and mb.longitude is not null
                     order by mb.is_primary desc, mb.id limit 1) b on true
     where m.accepts_test_payments and m.city_id = r.city_id
     order by (m.category::text in ('restaurant', 'restaurants_food')) desc, m.id
     limit 1;
    continue when v_shop.merchant_id is null;

    insert into public.guest (id, name)
    values (v_guest, 'Review customer')
    on conflict (id) do nothing;

    v_pickup := extensions.st_setsrid(
      extensions.st_makepoint(v_shop.longitude, v_shop.latitude), 4326)::extensions.geography;
    /* About 1.3 km north-east of the shop. */
    v_dropoff := extensions.st_setsrid(
      extensions.st_makepoint(v_shop.longitude + 0.008, v_shop.latitude + 0.009), 4326)::extensions.geography;

    v_order := gen_random_uuid();
    v_ref := 'RVW-' || upper(substr(md5(v_order::text), 1, 8));

    insert into public.order (id, reference, guest_id, merchant_id, branch_id, city_id, zone_id,
      channel, dropoff_label, dropoff_point, stage, confirmed_at, ready_at,
      payment_method, payment_status, subtotal_cents, delivery_fee_cents, total_cents, currency)
    values (v_order, v_ref, v_guest, v_shop.merchant_id, v_shop.branch_id, r.city_id, v_shop.zone_id,
      'web', 'Review customer · demo address', v_dropoff, 'ready', now(), now(),
      'card', 'paid', 120000, 20000, 140000, 'KES');
    insert into public.order_item (order_id, name, quantity, unit_price_cents, line_total_cents)
    values (v_order, 'Demo order', 1, 120000, 120000);
    insert into public.payment (reference, intent, order_id, city_id, amount_cents, currency, created_via,
      provider, provider_ref, is_test, state, paid_at)
    values ('NXP-' || v_ref, 'order', v_order, r.city_id, 140000, 'KES', 'guest_checkout',
      'paystack', v_ref, true, 'paid', now());
    insert into dispatch.review_demo (order_id, rider_id) values (v_order, r.id);

    insert into dispatch.job (order_id, city_id, zone_id, pickup_point, dropoff_point,
      pickup_label, dropoff_label, distance_km, state, round, radius_km)
    values (v_order, r.city_id, v_shop.zone_id, v_pickup, v_dropoff,
      v_shop.name, 'Review customer · demo address',
      round((extensions.st_distance(v_pickup, v_dropoff) / 1000.0)::numeric, 2),
      'offering', 1, 3)
    returning id into v_job;

    /* Ten minutes to answer, so a reviewer reading the card is not rushed. */
    insert into dispatch.offer (job_id, round, rank, rider_id, distance_km, eta_min,
      expires_at, outcome, direct, note)
    values (v_job, 1, 1, r.id, 0.5, 4, now() + interval '10 minutes', 'pending', true,
      'Review demo delivery');

    insert into public.order_event (order_id, kind, title, actor_type, actor_label)
    values (v_order, 'ready', 'Ready for the rider', 'system', 'Review rider demo');

    perform audit.log('system'::public.actor_type, 'live_ops', 'dispatch.review_demo_offered',
      p_target_type => 'order', p_target_id => v_order, p_target_label => v_ref,
      p_city_id => r.city_id, p_after => jsonb_build_object('rider_id', r.id, 'job_id', v_job));
    v_offered := v_offered + 1;
  end loop;

  return jsonb_build_object('ok', true, 'offered', v_offered, 'ended', v_ended);
end;
$$;

comment on function public.cron_review_rider_demo() is
  'Every 15 s: offers the online review rider a demo delivery at a review shop, and ends demos left for 45 minutes (20270348000100).';
revoke execute on function public.cron_review_rider_demo() from public, anon, authenticated;
grant execute on function public.cron_review_rider_demo() to service_role;

do $schedule$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('review-rider-demo', '15 seconds', 'select public.cron_review_rider_demo()');
  end if;
end
$schedule$;

-- ═══════════════════════════════════════════════ 3. the review shop timer leaves demos alone

-- cron_review_shop_orders: 20270343000100, skipping demo deliveries.
create or replace function public.cron_review_shop_orders()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  o record;
  v_to public.order_stage;
  v_title text;
  v_moved integer := 0;
begin
  for o in
    select ord.id, ord.reference, ord.city_id, ord.stage,
           coalesce(ord.fulfilment::text, 'delivery') as fulfilment
      from public.order ord
      join public.merchant m on m.id = ord.merchant_id and m.accepts_test_payments
     where ord.stage in ('placed', 'confirmed', 'preparing', 'ready', 'picked_up', 'arriving')
       and ord.payment_status in ('paid', 'collected')
       and coalesce(ord.fulfilment::text, 'delivery') in ('delivery', 'pickup')
       /* Not a review rider demo: the reviewer takes its steps (20270348000100). */
       and not exists (select 1 from dispatch.review_demo d where d.order_id = ord.id)
       and coalesce((select max(e.at) from public.order_event e where e.order_id = ord.id),
                    ord.placed_at)
           < now() - case when ord.stage = 'picked_up' then interval '3 minutes' else interval '1 minute' end
     order by ord.placed_at
     limit 200
     for update of ord skip locked
  loop
    begin
      if o.stage in ('placed', 'confirmed') then
        update public.order
           set stage = 'preparing', confirmed_at = coalesce(confirmed_at, now())
         where id = o.id;
        v_to := 'preparing'; v_title := 'Being prepared';
      elsif o.stage = 'preparing' then
        update public.order set stage = 'ready', ready_at = now() where id = o.id;
        v_to := 'ready';
        v_title := case when o.fulfilment = 'pickup' then 'Ready to collect' else 'Ready for the rider' end;
      elsif o.stage = 'ready' and o.fulfilment = 'pickup' then
        update public.order set stage = 'delivered', delivered_at = now() where id = o.id;
        v_to := 'delivered'; v_title := 'Collected';
      elsif o.stage = 'ready' then
        -- The rider's arrival time: four minutes on the road (three picked up, one arriving).
        update public.order
           set stage = 'picked_up', picked_up_at = now(),
               eta_at = now() + interval '4 minutes',
               promised_delivery_at = coalesce(promised_delivery_at, now() + interval '4 minutes')
         where id = o.id;
        v_to := 'picked_up'; v_title := 'Picked up by your rider';
      elsif o.stage = 'picked_up' then
        update public.order set stage = 'arriving' where id = o.id;
        v_to := 'arriving'; v_title := 'Your rider is nearly there';
      else
        update public.order
           set stage = 'delivered', delivered_at = now(), handed_to = 'guest'
         where id = o.id;
        v_to := 'delivered'; v_title := 'Delivered';
      end if;

      insert into public.order_event (order_id, kind, title, actor_type, actor_label, payload)
      values (o.id, v_to::text, v_title, 'system', '[System] · review shop',
              jsonb_build_object('review_shop', true));

      perform audit.log(
        p_actor_type => 'system'::public.actor_type, p_module => 'orders',
        p_action => 'order.review_shop_step', p_actor_label => '[System] · review shop',
        p_target_type => 'order', p_target_id => o.id, p_target_label => o.reference,
        p_city_id => o.city_id, p_context => jsonb_build_object('to', v_to::text));
      v_moved := v_moved + 1;
    exception when others then
      raise warning 'Review shop order % did not move on: %', o.reference, sqlerrm;
    end;
  end loop;

  return jsonb_build_object('ok', true, 'moved', v_moved);
end;
$$;

comment on function public.cron_review_shop_orders() is
  'Moves paid delivery and pickup orders at review shops (test tenants) on by one stage a minute (three minutes on the road), with no shop or rider (20270343000100).';

revoke execute on function public.cron_review_shop_orders() from public, anon, authenticated;
grant execute on function public.cron_review_shop_orders() to service_role;
