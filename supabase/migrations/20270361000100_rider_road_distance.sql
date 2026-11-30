-- Riders are paid on the road distance (owner, 30 Nov 2026: "its 90 shs per
-- km and factor in the rest the maps route was supposed to do"; "straight
-- line is just a fallback; we should have routes but not the defining
-- factor").
--
-- A trip's pay (fn_rider_trip_pay) and the trip distance riders see
-- (tripKm, payEstimate) come from dispatch.job.distance_km. Until now that
-- was the straight line from the shop to the customer, shorter than any
-- road, so riders were underpaid. Now:
--
-- 1. A new job starts on straight line x 1.3, a fair estimate of the road
--    (the straight line is kept in straight_km). A job is never held up for
--    a route.
-- 2. When the assigned rider opens the job, the Rider app asks the job-route
--    function (supabase/functions/job-route). It reads the job's pins with
--    rpc_my_job_route, asks Google Routes once for the road from the shop to
--    the customer, and stores it with rpc_job_route_set (service role only,
--    so a rider can ask for the route but never set it). distance_km becomes
--    the road distance; the route line is kept for the map.
-- 3. A job whose route is already stored answers from the store: Google is
--    asked once per job at most.
--
-- The rate itself is the city's rider rate card, set in the console by two
-- people (rpc_rate_card_draft_save, then rpc_rate_card_publish). Nairobi's,
-- per the owner: KES 180 a trip covering the first 2 km, KES 90 a km after,
-- KES 20 per 5 minutes of waiting after 10 free minutes, KES 100 when an
-- order is cancelled after pickup.
--
-- Rollback:
--   drop trigger job_road_estimate on dispatch.job;
--   drop function dispatch.tg_job_road_estimate(), public.rpc_my_job_route(uuid),
--     public.rpc_job_route_set(uuid, integer, integer, jsonb);
--   update dispatch.job set distance_km = straight_km where straight_km is not null;
--   alter table dispatch.job drop column straight_km, drop column route_km,
--     drop column route_seconds, drop column route_coordinates,
--     drop column route_source, drop column route_at;

alter table dispatch.job
  add column if not exists straight_km numeric(6,2),
  add column if not exists route_km numeric(7,2),
  add column if not exists route_seconds integer,
  add column if not exists route_coordinates jsonb,
  add column if not exists route_source text
    check (route_source is null or route_source in ('straight_line', 'google')),
  add column if not exists route_at timestamptz;

comment on column dispatch.job.distance_km is
  'The trip distance riders are paid on: the road distance from Google once stored (route_source google), else the straight line x 1.3 (20270361000100).';
comment on column dispatch.job.straight_km is
  'The straight line from the shop to the customer, kept when distance_km became the road estimate.';

insert into audit.action_registry (action, module, default_severity, money, description) values
  ('dispatch.route_set', 'riders', 'info', true,
   'A job''s road distance (what the rider is paid on) was set from Google Routes')
on conflict (action) do nothing;

-- ═══════════════════════════════════════════════ 1. the estimate

create or replace function dispatch.tg_job_road_estimate()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.distance_km is not null and new.route_source is null then
    new.straight_km := new.distance_km;
    new.distance_km := round(new.distance_km * 1.3, 2);
    new.route_source := 'straight_line';
  end if;
  return new;
end;
$$;
revoke execute on function dispatch.tg_job_road_estimate() from public, anon, authenticated;

create trigger job_road_estimate
  before insert on dispatch.job
  for each row execute function dispatch.tg_job_road_estimate();

-- ═══════════════════════════════════════════════ 2. the route, for the assigned rider

-- What the job-route function needs: the pins, and the route if one is stored.
-- Only the rider the job is assigned to, while it is open.
create or replace function public.rpc_my_job_route(p_job_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_rider uuid := dispatch.maps_rider_actor();
  j dispatch.job;
begin
  select * into j from dispatch.job
   where id = p_job_id and assigned_rider_id = v_rider
     and state in ('assigned', 'manual_assigned') and ended_at is null;
  if j.id is null then
    raise exception 'This job is not yours.' using errcode = 'P0002';
  end if;

  return jsonb_build_object(
    'contractVersion', '1',
    'jobId', j.id,
    'pickup', case when j.pickup_point is not null then jsonb_build_object(
      'latitude', extensions.st_y(j.pickup_point::extensions.geometry),
      'longitude', extensions.st_x(j.pickup_point::extensions.geometry)) end,
    'dropoff', case when j.dropoff_point is not null then jsonb_build_object(
      'latitude', extensions.st_y(j.dropoff_point::extensions.geometry),
      'longitude', extensions.st_x(j.dropoff_point::extensions.geometry)) end,
    'distanceKm', j.distance_km,
    'source', j.route_source,
    'route', case when j.route_source = 'google' then jsonb_build_object(
      'distanceKm', j.route_km, 'durationSeconds', j.route_seconds,
      'coordinates', coalesce(j.route_coordinates, '[]'::jsonb)) end);
end;
$$;
revoke execute on function public.rpc_my_job_route(uuid) from public, anon;
grant execute on function public.rpc_my_job_route(uuid) to authenticated;

-- Stores the road from Google. The job-route function only, with the service
-- role: a rider can ask for a route but never set what they are paid on.
-- The first route stored for a job stays.
create or replace function public.rpc_job_route_set(
  p_job_id uuid, p_distance_meters integer, p_duration_seconds integer, p_coordinates jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  j dispatch.job;
  v_km numeric;
begin
  if p_distance_meters is null or p_distance_meters not between 1 and 2000000
     or p_duration_seconds is null or p_duration_seconds not between 0 and 172800
     or jsonb_typeof(p_coordinates) <> 'array' or jsonb_array_length(p_coordinates) > 5000 then
    raise exception 'That is not a route.' using errcode = '22023';
  end if;

  select * into j from dispatch.job where id = p_job_id for update;
  if j.id is null then
    raise exception 'No such job.' using errcode = 'P0002';
  end if;
  if j.route_source = 'google' then
    return jsonb_build_object('ok', true, 'already', true, 'distanceKm', j.route_km);
  end if;
  if j.ended_at is not null or j.state in ('cancelled', 'completed') then
    return jsonb_build_object('ok', false, 'reason', 'job_ended');
  end if;

  v_km := round(p_distance_meters / 1000.0, 2);
  update dispatch.job
     set straight_km = coalesce(straight_km, distance_km),
         route_km = v_km, route_seconds = p_duration_seconds,
         route_coordinates = p_coordinates, route_source = 'google', route_at = now(),
         distance_km = v_km
   where id = j.id;

  perform audit.log('system'::public.actor_type, 'riders', 'dispatch.route_set',
    p_target_type => 'job', p_target_id => j.id, p_city_id => j.city_id,
    p_before => jsonb_build_object('distance_km', j.distance_km, 'source', j.route_source),
    p_after => jsonb_build_object('distance_km', v_km, 'source', 'google'));

  return jsonb_build_object('ok', true, 'distanceKm', v_km);
end;
$$;
revoke execute on function public.rpc_job_route_set(uuid, integer, integer, jsonb) from public, anon, authenticated;
grant execute on function public.rpc_job_route_set(uuid, integer, integer, jsonb) to service_role;
