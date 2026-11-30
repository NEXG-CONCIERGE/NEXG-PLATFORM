-- The Nairobi rider rate card (20270365000200): 180 for the first 2 km, 90
-- for each started km after, 20 per whole 5 minutes of waiting after the
-- first 10, and 100 for a trip cancelled after pickup.

begin;
create extension if not exists pgtap with schema extensions;
select plan(8);

create temp table t (k text primary key, v text) on commit drop;
insert into t values ('nbo', (select id::text from public.city where slug = 'nairobi'));

select is(
  (select count(*)::int from public.rider_rate_card
    where city_id = (select v::uuid from t where k = 'nbo') and status = 'current'
      and version = 'nairobi-2026-11'),
  1, 'Nairobi has the card, and it is the current one');

select is(
  (select jsonb_build_array(base_per_trip_kes, per_km_after_2km_kes,
                            paid_waiting_per_5min_kes, cancellation_after_pickup_kes)
     from public.rider_rate_card where version = 'nairobi-2026-11'),
  '[180, 90, 20, 100]'::jsonb, 'with the owner''s amounts');

select is((public.fn_rider_trip_pay((select v::uuid from t where k = 'nbo'), 1.5) ->> 'totalKes')::int,
  180, 'a short trip pays the 180 base');
select is((public.fn_rider_trip_pay((select v::uuid from t where k = 'nbo'), 5) ->> 'totalKes')::int,
  450, '5 km pays 180 + 3 x 90');
select is((public.fn_rider_trip_pay((select v::uuid from t where k = 'nbo'), 4.2) ->> 'totalKes')::int,
  450, 'a started km counts: 4.2 km pays 180 + 3 x 90');
select is((public.fn_rider_trip_pay((select v::uuid from t where k = 'nbo'), 2, 9) ->> 'waitingKes')::int,
  0, 'the first 10 minutes of waiting are free');
select is((public.fn_rider_trip_pay((select v::uuid from t where k = 'nbo'), 2, 27) ->> 'waitingKes')::int,
  60, '27 minutes waiting pays 3 x 20');
select is((public.fn_rider_trip_pay((select v::uuid from t where k = 'nbo'), 5, 0, true) ->> 'totalKes')::int,
  100, 'cancelled after pickup pays 100');

select * from finish();
rollback;
