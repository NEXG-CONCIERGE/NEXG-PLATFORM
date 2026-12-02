-- merchant_public works out today's opening hours once per merchant, not
-- three times (database slowdowns of 1-2 Dec 2026; fix 4 in
-- docs/stress-test-2026-12.md).
--
-- Why: merchant_public has the largest total time of any statement in
-- production (6,177 anonymous reads since the 30 Nov restart, 268 s). Its
-- three hours columns each called public.fn_merchant_effective_hours for the
-- same merchant, branch and day, so every merchant cost three plpgsql calls
-- per read (EXPLAIN on production shows three identical function scans per
-- row). Discovery's store list, 5,518 of those reads, asks for every live
-- merchant with these columns.
--
-- The change: the function is called once per merchant, in a LEFT JOIN
-- LATERAL, and the three columns read that one answer. Nothing else changes:
-- the same 35 columns with the same names, types and order (so the four views
-- built on this one, catalogue_menu_public, featured_live_v,
-- promotion_banner_v and public_showing, stay as they are), the same rows and
-- the same security (the view still runs as its owner).
--
-- The function returns at most one row: each step returns as soon as it
-- finds an answer, and the weekly step takes one row. So the join never
-- repeats a merchant, and with no answer the three columns are null, as
-- before.
--
-- Trade-off, by design: a read that does not ask for the hours columns (an id
-- lookup, a search by name, the checkout's category check) now pays one
-- hours call for each merchant it returns, where it paid none, because the
-- old subqueries were skipped when their columns were not selected. Those are
-- about one read in seven, mostly for one merchant, and one call costs about
-- 20 buffer reads on a warm connection. The store list, which paid three calls
-- for every merchant, pays one.

create or replace view public.merchant_public
with (security_invoker = false)
as
select
  m.id,
  m.trading_name,
  m.category,
  m.category_other,
  m.cover_photo_path,
  m.featured,
  c.slug as city_slug,
  c.name as city_name,
  b.name as branch_name,
  b.address_text as branch_address,
  b.latitude as branch_latitude,
  b.longitude as branch_longitude,
  m.went_live_at as listed_at,
  m.explore_visible,
  m.concierge_pick,
  m.accepting_orders,
  m.busy_mode_until,
  m.closed_early_at,
  m.pay_on_delivery as pay_on_delivery_enabled,
  m.pay_on_delivery_cap_kes,
  m.prep_minutes,
  m.parent_merchant_id,
  h.opens as opens_today,
  h.closes as closes_today,
  h.closed as closed_today,
  case when m.health_band = 'green' then 'green' end as health_badge,
  m.subcategory,
  coalesce(
    (select active_zone.id from public.zone active_zone where active_zone.id = b.zone_id and active_zone.active),
    (select z.id from public.zone_for_point(b.longitude, b.latitude) z)
  ) as zone_id,
  m.category_key,
  m.min_order_kes,
  coalesce((select jsonb_agg(jsonb_build_object('key', k.key, 'label', k.label, 'value', m.answers -> k.key)
                             order by k.sort, k.label)
              from public.merchant_public_answer_key k
             where m.answers ? k.key
               and jsonb_typeof(m.answers -> k.key) <> 'null'
               and coalesce(m.answers ->> k.key, '') not in ('', 'none', '[]', '{}')), '[]'::jsonb) as public_answers,
  (select count(*)::integer from public.order_rating r
    where r.merchant_id = m.id and r.about in ('order', 'food')) as rating_count,
  (select case when count(*) >= 3 then round(avg(r.stars)::numeric, 1) end from public.order_rating r
    where r.merchant_id = m.id and r.about in ('order', 'food')) as rating_avg,
  m.accepts_test_payments as is_test,
  m.short_description
from public.merchant m
join public.city c on c.id = m.city_id
left join public.merchant_branch b on b.merchant_id = m.id and b.is_primary
left join lateral public.fn_merchant_effective_hours(m.id, b.id, current_date) h on true
where m.status = 'live'
  and m.explore_visible
  and m.deleted_at is null
  and (not m.accepts_test_payments or (select authz.sees_test_tenants()));
