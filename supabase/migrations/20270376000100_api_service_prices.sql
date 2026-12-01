-- Prices for the services businesses book through the API (owner, 1 Dec 2026:
-- "Yes, add them").
--
-- POST /v1/orders prices a service from the fee setting its api_service row
-- names in price_key (fn_price_api_service, 20261219000100): a price in
-- shillings, per passenger for a ride and once for a venue booking. The city's
-- delivery band fee (rides) and service fee are added on top, as for every
-- other service. Couriers are priced by the delivery check instead
-- (20270302000200) and need nothing here.
--
-- Three of those settings never existed, so airport transfers, intercity
-- transfers and venue bookings could not be priced, the console had nowhere to
-- set them, and a live booking of them was always refused ("That service is
-- not priced yet").
--
-- This adds the three as per-city fee settings, like the other guest fees: set
-- in Console > Settings > Fees & dispatch, with the usual two-person approval
-- (Finance and an operations manager), taking effect from the next midnight.
-- No price is set here and none is invented: until Finance sets one, a service
-- stays unpriced and a live booking of it is refused exactly as before; the
-- sandbox keeps its sample price.
--
-- settings.pricing_v and its public mirror gain three columns at the end, so
-- the console shows each city's current price. Nothing else in either view
-- changes.
--
-- Rollback: delete from settings.version and settings.definition where key in
-- ('fees.service.airport_transfer', 'fees.service.intercity_transfer',
-- 'fees.service.venue_booking'); drop view public.settings_pricing_v; recreate
-- settings.pricing_v (20260101011200) and public.settings_pricing_v
-- (20260101011800) as they were, with their grants.

insert into settings.definition
  (key, "group", scope_kind, value_type, unit, label, help,
   sensitive, can_be_immediate, approval_pair, reader_modules, default_value, sort)
values
  ('fees.service.airport_transfer', 'fees', 'city', 'money', 'KES',
   'API · Airport transfer, per passenger',
   'What a business pays per passenger for an airport transfer it books through the API. The delivery band fee and the service fee are added on top. Empty means not offered: a live booking is refused.',
   true, false, 'finance+ops_manager', '{orders}', null, 140),
  ('fees.service.intercity_transfer', 'fees', 'city', 'money', 'KES',
   'API · Intercity transfer, per passenger',
   'What a business pays per passenger for an intercity transfer it books through the API. The delivery band fee and the service fee are added on top. Empty means not offered: a live booking is refused.',
   true, false, 'finance+ops_manager', '{orders}', null, 141),
  ('fees.service.venue_booking', 'fees', 'city', 'money', 'KES',
   'API · Venue booking, per booking',
   'What a business pays for a venue it books through the API, once per booking whatever the number of guests. The service fee is added on top. Empty means not offered: a live booking is refused.',
   true, false, 'finance+ops_manager', '{orders}', null, 142)
on conflict (key) do nothing;

/* As in 20260101011200, with the three API service prices added at the end. */
create or replace view settings.pricing_v
with (security_invoker = true) as
select
  c.id as city_id,
  cat.category,
  settings.fn_num('fees.commission', c.id, cat.category) as commission_pct,
  settings.fn_int('fees.min_order', c.id, cat.category) as min_order,
  coalesce(settings.fn_bool('fees.featured_eligible', c.id, cat.category), false) as featured_eligible,
  settings.fn_text('fees.category_note', c.id, cat.category) as note,
  settings.fn_int('fees.delivery.band_1', c.id) as delivery_band_1,
  settings.fn_int('fees.delivery.band_2', c.id) as delivery_band_2,
  settings.fn_int('fees.delivery.band_3', c.id) as delivery_band_3,
  settings.fn_int('fees.night_surcharge', c.id) as night_surcharge,
  settings.fn_num('fees.service_pct', c.id) as service_pct,
  settings.fn_int('fees.concierge_flat', c.id) as concierge_flat,
  settings.fn_int('fees.small_basket_threshold', c.id) as small_basket_threshold,
  settings.fn_int('fees.small_basket_fee', c.id) as small_basket_fee,
  settings.fn_int('fees.cash_handling', c.id) as cash_handling,
  settings.fn_text('fees.host_credit_rule', c.id) as host_credit_rule,
  settings.fn_int('fees.service.airport_transfer', c.id) as api_airport_transfer,
  settings.fn_int('fees.service.intercity_transfer', c.id) as api_intercity_transfer,
  settings.fn_int('fees.service.venue_booking', c.id) as api_venue_booking
from public.city c
cross join lateral (
  select unnest(coalesce(
    (select array_agg(x) from jsonb_array_elements_text(
       settings.fn_value('fees.categories')) x),
    array['food_drinks', 'laundry_cleaning', 'flowers_gifts',
          'pharmacy', 'beauty_fashion', 'concierge_offplatform'])) as category
) cat;

/* Re-expanded, so the console sees the new columns; grants are kept. */
create or replace view public.settings_pricing_v
with (security_invoker = true) as select * from settings.pricing_v;
