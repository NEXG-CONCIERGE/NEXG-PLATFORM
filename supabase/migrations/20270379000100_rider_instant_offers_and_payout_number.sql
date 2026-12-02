-- Rider app fixes from the owner's testing (1 Dec 2026):
--   "IT TAKES LONG FOR THEM TO GET JOBS IT SHOULD BE IMMEDIATE"
--   "MPESA PAYOUTS HAVE TO HAVE A PRE SET NUMBER AND ONE SHOULD BE ABLE TO WITHDRAW"
--
-- 1. An approved rider's M-Pesa number starts as their own Kenyan phone,
--    already verified (owner, 1 Dec 2026: "M-Pesa number for cash withdrawal
--    should already be verified"): approval is the check, so no code is sent
--    and the phone need not have been confirmed by text at sign-up.
--    20260101004600 deliberately leaves it empty while the rider applies, so
--    the payout step is not ticked before the applicant has seen it; that
--    stays. Now it is filled when the rider becomes active (and for active
--    riders who still have none), so an approved rider can withdraw straight
--    away and can still change it. Review riders get theirs the same way.
--    payout_msisdn_changed_at stays empty, so no 24-hour wait applies.
--
-- 2. The review rider's demo deliveries come at once: going online offers one
--    straight away (trigger below), the next comes 5 seconds after the last
--    instead of 30, and the timer runs every 5 seconds instead of 15. Real
--    riders and real dispatch are untouched.
--
-- Rollback: drop the triggers rider_payout_number_on_activation and
-- review_rider_online_demo with their functions; re-run cron_review_rider_demo
-- from 20270364000200 and schedule review-rider-demo at '15 seconds'. Payout
-- numbers filled here stay (they are the riders' own phones).

-- ═══════════════════════════════════════════════ 1. the M-Pesa number

create or replace function public.tg_rider_payout_number_on_activation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.status = 'active' and new.payout_msisdn is null and new.offboarded_at is null
     and new.phone ~ '^\+254[17][0-9]{8}$' then
    new.payout_msisdn := new.phone;
  end if;
  return new;
end;
$$;

comment on function public.tg_rider_payout_number_on_activation() is
  'An approved rider''s M-Pesa number starts as their own Kenyan phone, verified by approval (20270379000100).';
revoke execute on function public.tg_rider_payout_number_on_activation() from public, anon, authenticated;

drop trigger if exists rider_payout_number_on_activation on public.rider;
create trigger rider_payout_number_on_activation
  before insert or update of status on public.rider
  for each row execute function public.tg_rider_payout_number_on_activation();

-- Active riders who still have no number.
update public.rider
   set payout_msisdn = phone
 where status = 'active' and payout_msisdn is null and offboarded_at is null
   and phone ~ '^\+254[17][0-9]{8}$';

-- ═══════════════════════════════════════════════ 2. demo deliveries at once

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
                        where dm.rider_id = x.id and dm.created_at > now() - interval '5 seconds')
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
  'Every 5 s, and when a review rider goes online: offers the online review rider a demo delivery near them, one situation in turn, plays the shop and live operations for it, and ends demos left for 45 minutes (20270364000100, 20270364000200, 20270379000100).';
revoke execute on function public.cron_review_rider_demo() from public, anon, authenticated;
grant execute on function public.cron_review_rider_demo() to service_role;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('review-rider-demo', '5 seconds', 'select public.cron_review_rider_demo()');
  end if;
end
$$;

/* Going online offers the review rider a demo at once. A failure here never
   stops the rider going online: the timer offers one 5 seconds later. */
create or replace function public.tg_review_rider_online_demo()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.is_review and new.status = 'active' and new.presence = 'online'
     and old.presence is distinct from 'online' then
    begin
      perform public.cron_review_rider_demo();
    exception when others then
      raise warning 'review rider demo on going online: %', sqlerrm;
    end;
  end if;
  return null;
end;
$$;

comment on function public.tg_review_rider_online_demo() is
  'A review rider going online is offered a demo delivery at once (20270379000100).';
revoke execute on function public.tg_review_rider_online_demo() from public, anon, authenticated;

drop trigger if exists review_rider_online_demo on public.rider;
create trigger review_rider_online_demo
  after update of presence on public.rider
  for each row execute function public.tg_review_rider_online_demo();
