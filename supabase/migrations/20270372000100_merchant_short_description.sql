-- A live business's short description, shown on its store.
--
-- The Business page has had a "Short description" box (up to 160 characters)
-- since the workspace redesign, but a live merchant could not type in it: the
-- page is read-only for live businesses and there was nowhere to keep the text
-- (owner, 1 Dec 2026: Lorenzo dry cleaners could not fill it in). This adds the
-- column, a save that only the business's owner or a manager may call (the
-- same rule as the logo and banner, 20270130009700), and the text on
-- merchant_public so Discovery can show it on the store page.
--
-- The website and Discovery read the text in ways that tolerate this
-- migration not having run yet: the save says it is unavailable, and the
-- store page opens without the line.

alter table public.merchant add column if not exists short_description text;

alter table public.merchant drop constraint if exists merchant_short_description_length;
alter table public.merchant add constraint merchant_short_description_length
  check (short_description is null or char_length(short_description) between 1 and 160);

/*
 * Set or clear the description. Surrounding spaces are trimmed; empty text
 * clears it. Returns what was stored, so the page shows exactly that.
 */
create or replace function public.rpc_merchant_set_short_description(
  p_merchant_id uuid,
  p_text text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_text text := nullif(btrim(coalesce(p_text, '')), '');
begin
  if not authz.manages_merchant_brand(p_merchant_id::text) then
    raise exception 'Only the owner or a manager can change the description.'
      using errcode = 'insufficient_privilege';
  end if;

  if char_length(v_text) > 160 then
    raise exception 'Keep the description to 160 characters.'
      using errcode = 'invalid_parameter_value';
  end if;

  update public.merchant
     set short_description = v_text, updated_at = now()
   where id = p_merchant_id;

  perform audit.log('merchant_user'::public.actor_type, 'merchants',
    'merchant.description_changed',
    p_target_type => 'merchant', p_target_id => p_merchant_id);

  return v_text;
end;
$$;

revoke all on function public.rpc_merchant_set_short_description(uuid, text) from public, anon;
grant execute on function public.rpc_merchant_set_short_description(uuid, text) to authenticated;

-- merchant_public: 20270228000300 unchanged, plus short_description at the end.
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
  (select h.opens from public.fn_merchant_effective_hours(m.id, b.id, current_date) h) as opens_today,
  (select h.closes from public.fn_merchant_effective_hours(m.id, b.id, current_date) h) as closes_today,
  (select h.closed from public.fn_merchant_effective_hours(m.id, b.id, current_date) h) as closed_today,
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
where m.status = 'live'
  and m.explore_visible
  and m.deleted_at is null
  and (not m.accepts_test_payments or (select authz.sees_test_tenants()));
