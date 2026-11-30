-- The Nairobi rider rate card, put on file here at the owner's request
-- (30 Nov 2026: "its 90 shs per km", with a 180 base, 20 per 5 minutes of
-- waiting after the free minutes, and 100 for a trip cancelled after pickup;
-- then "theres no rate card editor, just hard code this for now").
--
-- The usual way is the console's two-person publish (rpc_rate_card_publish).
-- The console had no editor to reach it, so the owner asked for the card to
-- be set directly. A card published from the console later archives this one
-- as any new card does (rider_rate_card_one_current).
--
-- Only when Nairobi has no current card, so a card published before this
-- runs is left alone. What a trip pays is fn_rider_trip_pay: 180 covers the
-- first 2 km, then 90 for each started km; waiting pays 20 for each whole
-- 5 minutes after dispatch.paid_wait_grace_min (10 in Nairobi). With this
-- card, riders' deliveries write pay, and the review rider's demos show it.
--
-- Rollback: update public.rider_rate_card set status = 'archived'
--            where version = 'nairobi-2026-11' and status = 'current';

with card as (
  insert into public.rider_rate_card (
    city_id, version, effective_from, status,
    base_per_trip_kes, per_km_after_2km_kes, paid_waiting_per_5min_kes,
    cancellation_after_pickup_kes)
  select c.id, 'nairobi-2026-11', now(), 'current', 180, 90, 20, 100
    from public.city c
   where c.slug = 'nairobi'
     and not exists (select 1 from public.rider_rate_card r
                      where r.city_id = c.id and r.status = 'current')
  returning *
)
select audit.log(
  'system'::public.actor_type, 'riders', 'rate_card.published',
  p_target_type => 'rate_card', p_target_id => card.id, p_city_id => card.city_id,
  p_after => to_jsonb(card),
  p_reason => 'Set by migration 20270365000200 at the owner''s request: the console had no rate card editor.',
  p_severity => 'high'::public.audit_severity)
  from card;
