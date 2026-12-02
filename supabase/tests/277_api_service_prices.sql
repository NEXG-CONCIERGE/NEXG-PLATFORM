-- API service prices (20270377000100): airport transfers, intercity transfers
-- and venue bookings get per-city fee settings with two-person approval, the
-- console's pricing view shows them, and a service stays unpriced (so a live
-- booking is refused) until Finance sets a price.

begin;
create extension if not exists pgtap with schema extensions;
select plan(9);

create temp table t_city on commit drop as
  select c.id from public.city c order by c.id limit 1;

select results_eq(
  $$ select key, "group", scope_kind::text, value_type::text, unit, approval_pair, can_be_immediate
     from settings.definition
     where key in ('fees.service.airport_transfer', 'fees.service.intercity_transfer',
                   'fees.service.venue_booking')
     order by key $$,
  $$ values
       ('fees.service.airport_transfer', 'fees', 'city', 'money', 'KES', 'finance+ops_manager', false),
       ('fees.service.intercity_transfer', 'fees', 'city', 'money', 'KES', 'finance+ops_manager', false),
       ('fees.service.venue_booking', 'fees', 'city', 'money', 'KES', 'finance+ops_manager', false) $$,
  'the three API service prices are per-city fee settings with two-person approval');

select has_column('public', 'settings_pricing_v', 'api_airport_transfer',
  'the console reads the airport transfer price');
select has_column('public', 'settings_pricing_v', 'api_intercity_transfer',
  'the console reads the intercity transfer price');
select has_column('public', 'settings_pricing_v', 'api_venue_booking',
  'the console reads the venue booking price');

select ok(
  (select p.api_airport_transfer is null and p.api_intercity_transfer is null
          and p.api_venue_booking is null
   from public.settings_pricing_v p where p.city_id = (select id from t_city) limit 1),
  'no price is invented: each stays empty until Finance sets it');
select ok(
  (select (public.fn_price_api_service((select id from t_city), s, 2) ->> 'ok')::boolean = false
   from public.api_service s where s.code = 'airport_transfer'),
  'an unpriced transfer cannot be priced, so a live booking is refused');

insert into settings.version (key, scope_kind, scope_city_id, value, status, effective_from, reason)
select x.k, 'city', (select id from t_city), to_jsonb(x.v), 'active',
       now() - interval '1 minute', 'API service prices test'
from (values ('fees.service.airport_transfer', 2500),
             ('fees.service.intercity_transfer', 1800),
             ('fees.service.venue_booking', 12000)) x(k, v);

select ok(
  (select p.api_airport_transfer = 2500 and p.api_intercity_transfer = 1800
          and p.api_venue_booking = 12000
   from public.settings_pricing_v p where p.city_id = (select id from t_city) limit 1),
  'the console shows each price once it is set');
select is(
  (select (public.fn_price_api_service((select id from t_city), s, 3) ->> 'subtotal_cents')::bigint
   from public.api_service s where s.code = 'airport_transfer'),
  750000::bigint,
  'a transfer is priced per passenger');
select is(
  (select (public.fn_price_api_service((select id from t_city), s, 40) ->> 'units')::integer
   from public.api_service s where s.code = 'venue_booking'),
  1,
  'a venue booking is priced once, whatever the number of guests');

select * from finish();
rollback;
