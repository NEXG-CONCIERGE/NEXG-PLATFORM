-- Discovery's banner cards, managed from the console (Marketing → Discovery banners).
--
-- The cards in the carousel at the top of the Discovery page ("Your next trip, sorted",
-- "Make someone smile", ...) were hard-coded in discovery/src/data/homepageFeatures.ts.
-- They now live in public.discovery_banner, seeded with those ten, and Discovery reads them
-- (keeping the hard-coded list as its fallback when the read fails or returns nothing).
--
-- * Everyone reads active banners inside their dates; staff who reach the featured module
--   read them all.
-- * Only staff with full access to the featured module (Growth, Finance, super admins:
--   authz.can_review_featured) change them, through the RPCs below, each written to the
--   audit log. Nobody writes the table directly.
-- * A banner's picture is either an upload in the public "discovery-banners" bucket
--   (image_path) or one of the ten pictures shipped with Discovery (builtin_image, the
--   seeded rows only; Discovery serves them at /discover/assets/homepage-features/<file>).
-- * category_ids are Discovery's category ids (restaurants-food, ...). The first is the one
--   the card opens and labels; the rest are related. Discovery skips a card whose first
--   category it does not know.
--
-- Undo (nothing else depends on it):
--   drop function if exists public.rpc_discovery_banner_save(uuid, jsonb);
--   drop function if exists public.rpc_discovery_banner_set_active(uuid, boolean);
--   drop function if exists public.rpc_discovery_banner_reorder(uuid[]);
--   drop function if exists public.rpc_discovery_banner_delete(uuid);
--   drop policy if exists discovery_banners_public_read on storage.objects;
--   drop policy if exists discovery_banners_staff_insert on storage.objects;
--   drop policy if exists discovery_banners_staff_update on storage.objects;
--   drop policy if exists discovery_banners_staff_delete on storage.objects;
--   drop function if exists authz.discovery_banner_audit_json(public.discovery_banner);
--   drop function if exists authz.can_edit_discovery_banners();
--   (then empty and delete the discovery-banners bucket in the Storage dashboard;
--    Storage refuses a direct delete from storage.buckets)
--   delete from audit.action_registry where action like 'discovery_banner.%';
--   drop table if exists public.discovery_banner;

-- ═══════════════════════════════════════════ who may change them

/* Full access to the featured module, as for approving merchants' featured pictures, and the
   staff checks of authz.reaches_module (an active login on its work email). */
create or replace function authz.can_edit_discovery_banners()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select authz.can_review_featured() and authz.reaches_module('featured')
$$;

revoke all on function authz.can_edit_discovery_banners() from public;
grant execute on function authz.can_edit_discovery_banners() to authenticated, service_role;

-- ═══════════════════════════════════════════ the table

create table if not exists public.discovery_banner (
  id uuid primary key default gen_random_uuid(),
  /* The seeded cards' old ids (dinner-plans, ...); null for banners added in the console. */
  slug text unique,
  title text not null,
  description text not null,
  action_label text not null,
  accent text not null,
  category_ids text[] not null,
  image_path text,
  builtin_image text,
  sort integer not null default 0,
  is_active boolean not null default true,
  starts_at timestamptz,
  ends_at timestamptz,
  created_at timestamptz not null default now(),
  created_by uuid references public.staff_user (id) on delete set null,
  updated_at timestamptz not null default now(),
  updated_by uuid references public.staff_user (id) on delete set null,

  constraint discovery_banner_slug_shape check (slug is null or slug ~ '^[a-z0-9-]{1,60}$'),
  constraint discovery_banner_title_length check (char_length(btrim(title)) between 1 and 60),
  constraint discovery_banner_description_length check (char_length(btrim(description)) between 1 and 160),
  constraint discovery_banner_action_length check (char_length(btrim(action_label)) between 1 and 40),
  constraint discovery_banner_accent_hex check (accent ~ '^#[0-9a-f]{6}$'),
  constraint discovery_banner_categories check (
    cardinality(category_ids) between 1 and 4
    and array_to_string(category_ids, ',') ~ '^[a-z0-9-]{1,40}(,[a-z0-9-]{1,40}){0,3}$'),
  constraint discovery_banner_image_path_shape check (
    image_path is null
    or image_path ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](jpg|png|webp)$'),
  constraint discovery_banner_builtin_shape check (builtin_image is null or builtin_image ~ '^[0-9a-z-]{1,60}[.]webp$'),
  constraint discovery_banner_has_picture check (image_path is not null or builtin_image is not null),
  constraint discovery_banner_dates check (starts_at is null or ends_at is null or ends_at > starts_at)
);

comment on table public.discovery_banner is
  'The banner cards in the carousel at the top of the Discovery page. Changed only through rpc_discovery_banner_* (console Marketing → Discovery banners).';

create index if not exists discovery_banner_sort_idx on public.discovery_banner (sort, created_at);

alter table public.discovery_banner enable row level security;

revoke all on public.discovery_banner from anon, authenticated;
grant select on public.discovery_banner to anon, authenticated;
grant all on public.discovery_banner to service_role;

/* What the Discovery page shows: switched on and inside its dates. */
create policy discovery_banner_public_read on public.discovery_banner
  for select to anon, authenticated
  using (
    is_active
    and (starts_at is null or starts_at <= now())
    and (ends_at is null or ends_at > now()));

/* The console lists every banner, switched off and scheduled ones too. */
create policy discovery_banner_staff_read on public.discovery_banner
  for select to authenticated
  using ((select authz.reaches_module('featured')));

-- ═══════════════════════════════════════════ the pictures

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('discovery-banners', 'discovery-banners', true, 5 * 1024 * 1024,
        array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

create policy discovery_banners_public_read on storage.objects
  for select to public
  using (bucket_id = 'discovery-banners');

create policy discovery_banners_staff_insert on storage.objects
  for insert to authenticated
  with check (bucket_id = 'discovery-banners' and (select authz.can_edit_discovery_banners()));

create policy discovery_banners_staff_update on storage.objects
  for update to authenticated
  using (bucket_id = 'discovery-banners' and (select authz.can_edit_discovery_banners()))
  with check (bucket_id = 'discovery-banners' and (select authz.can_edit_discovery_banners()));

create policy discovery_banners_staff_delete on storage.objects
  for delete to authenticated
  using (bucket_id = 'discovery-banners' and (select authz.can_edit_discovery_banners()));

-- ═══════════════════════════════════════════ the audit log

insert into audit.action_registry (action, module, default_severity, needs_review, two_person, money, description)
values
  ('discovery_banner.created', 'featured', 'info', false, false, false,
   'Staff added a banner card to the Discovery page'),
  ('discovery_banner.updated', 'featured', 'info', false, false, false,
   'Staff changed a Discovery banner card (words, picture, categories or dates)'),
  ('discovery_banner.switched_on', 'featured', 'info', false, false, false,
   'Staff switched a Discovery banner card on'),
  ('discovery_banner.switched_off', 'featured', 'info', false, false, false,
   'Staff switched a Discovery banner card off'),
  ('discovery_banner.reordered', 'featured', 'info', false, false, false,
   'Staff changed the order of the Discovery banner cards'),
  ('discovery_banner.deleted', 'featured', 'notice', false, false, false,
   'Staff deleted a Discovery banner card')
on conflict (action) do update
set module = excluded.module,
    default_severity = excluded.default_severity,
    description = excluded.description;

-- ═══════════════════════════════════════════ changing them

/* The fields a person edits, as the audit log records them. Kept out of public: a public
   function taking the row would show up as a computed field in the generated types. */
create or replace function authz.discovery_banner_audit_json(p_row public.discovery_banner)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object(
    'title', p_row.title, 'description', p_row.description, 'action_label', p_row.action_label,
    'accent', p_row.accent, 'category_ids', to_jsonb(p_row.category_ids),
    'image_path', p_row.image_path, 'builtin_image', p_row.builtin_image,
    'is_active', p_row.is_active, 'starts_at', p_row.starts_at, 'ends_at', p_row.ends_at)
$$;

revoke all on function authz.discovery_banner_audit_json(public.discovery_banner) from public, anon, authenticated;

/*
 * Add (p_id null) or change a banner. p_banner holds title, description, action_label,
 * accent, category_ids, image_path, is_active, starts_at and ends_at. A changed banner keeps
 * its built-in picture until a new image_path replaces it; a new one needs an image_path.
 */
create or replace function public.rpc_discovery_banner_save(p_id uuid, p_banner jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me uuid := authz.staff_id();
  v_before public.discovery_banner;
  v_row public.discovery_banner;
  v_categories text[];
  v_image text := nullif(btrim(coalesce(p_banner ->> 'image_path', '')), '');
  v_accent text := lower(btrim(coalesce(p_banner ->> 'accent', '')));
begin
  if not authz.can_edit_discovery_banners() then
    raise exception 'Not allowed: changing Discovery banners needs full access to Featured slots'
      using errcode = '42501';
  end if;
  if p_banner is null or jsonb_typeof(p_banner) <> 'object' then
    raise exception 'Banner details are missing' using errcode = '22023';
  end if;
  if jsonb_typeof(p_banner -> 'category_ids') is distinct from 'array' then
    raise exception 'Choose at least one category' using errcode = '22023';
  end if;
  select coalesce(array_agg(value order by ordinality), '{}') into v_categories
    from jsonb_array_elements_text(p_banner -> 'category_ids') with ordinality;
  if cardinality(v_categories) = 0 then
    raise exception 'Choose at least one category' using errcode = '22023';
  end if;

  if p_id is not null then
    select * into v_before from public.discovery_banner where id = p_id for update;
    if not found then
      raise exception 'That banner no longer exists' using errcode = 'P0002';
    end if;
  elsif v_image is null then
    raise exception 'Upload a picture for the banner' using errcode = '22023';
  end if;

  begin
    if p_id is null then
      insert into public.discovery_banner (title, description, action_label, accent, category_ids,
        image_path, sort, is_active, starts_at, ends_at, created_by, updated_by)
      values (btrim(p_banner ->> 'title'), btrim(p_banner ->> 'description'),
        btrim(p_banner ->> 'action_label'), v_accent, v_categories, v_image,
        coalesce((select max(sort) from public.discovery_banner), 0) + 10,
        coalesce((p_banner ->> 'is_active')::boolean, true),
        nullif(p_banner ->> 'starts_at', '')::timestamptz, nullif(p_banner ->> 'ends_at', '')::timestamptz,
        v_me, v_me)
      returning * into v_row;
    else
      update public.discovery_banner
         set title = btrim(p_banner ->> 'title'),
             description = btrim(p_banner ->> 'description'),
             action_label = btrim(p_banner ->> 'action_label'),
             accent = v_accent,
             category_ids = v_categories,
             image_path = coalesce(v_image, image_path),
             builtin_image = case when v_image is null then builtin_image end,
             is_active = coalesce((p_banner ->> 'is_active')::boolean, is_active),
             starts_at = nullif(p_banner ->> 'starts_at', '')::timestamptz,
             ends_at = nullif(p_banner ->> 'ends_at', '')::timestamptz,
             updated_at = now(),
             updated_by = v_me
       where id = p_id
      returning * into v_row;
    end if;
  exception
    when not_null_violation or check_violation then
      raise exception '%', case
        when sqlerrm like '%title%' then 'The title needs 1 to 60 characters'
        when sqlerrm like '%description%' then 'The description needs 1 to 160 characters'
        when sqlerrm like '%action%' then 'The button text needs 1 to 40 characters'
        when sqlerrm like '%accent%' then 'The accent colour must look like #ffb244'
        when sqlerrm like '%categories%' then 'Choose one to four categories'
        when sqlerrm like '%image%' or sqlerrm like '%picture%' then 'Upload a picture for the banner'
        when sqlerrm like '%dates%' then 'The end date must be after the start date'
        else 'The banner could not be saved' end
        using errcode = '22023';
    when invalid_datetime_format or datetime_field_overflow or invalid_text_representation then
      raise exception 'A date or the on/off switch is not valid' using errcode = '22023';
  end;

  perform audit.log('staff'::public.actor_type, 'featured',
    case when p_id is null then 'discovery_banner.created' else 'discovery_banner.updated' end,
    p_actor_id => v_me, p_target_type => 'discovery_banner', p_target_id => v_row.id,
    p_target_label => v_row.title,
    p_before => case when p_id is null then null else authz.discovery_banner_audit_json(v_before) end,
    p_after => authz.discovery_banner_audit_json(v_row));

  return jsonb_build_object('ok', true, 'id', v_row.id);
end;
$$;

create or replace function public.rpc_discovery_banner_set_active(p_id uuid, p_active boolean)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me uuid := authz.staff_id();
  v_row public.discovery_banner;
begin
  if not authz.can_edit_discovery_banners() then
    raise exception 'Not allowed: changing Discovery banners needs full access to Featured slots'
      using errcode = '42501';
  end if;
  if p_active is null then
    raise exception 'Say whether the banner is on or off' using errcode = '22023';
  end if;

  update public.discovery_banner
     set is_active = p_active, updated_at = now(), updated_by = v_me
   where id = p_id and is_active is distinct from p_active
  returning * into v_row;

  if found then
    perform audit.log('staff'::public.actor_type, 'featured',
      case when p_active then 'discovery_banner.switched_on' else 'discovery_banner.switched_off' end,
      p_actor_id => v_me, p_target_type => 'discovery_banner', p_target_id => v_row.id,
      p_target_label => v_row.title,
      p_before => jsonb_build_object('is_active', not p_active),
      p_after => jsonb_build_object('is_active', p_active));
  elsif not exists (select 1 from public.discovery_banner where id = p_id) then
    raise exception 'That banner no longer exists' using errcode = 'P0002';
  end if;

  return jsonb_build_object('ok', true, 'id', p_id, 'is_active', p_active);
end;
$$;

/* The new order, first card first. Every banner must be named exactly once. */
create or replace function public.rpc_discovery_banner_reorder(p_ids uuid[])
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me uuid := authz.staff_id();
  v_before jsonb;
begin
  if not authz.can_edit_discovery_banners() then
    raise exception 'Not allowed: changing Discovery banners needs full access to Featured slots'
      using errcode = '42501';
  end if;

  perform 1 from public.discovery_banner for update;
  if p_ids is null
     or cardinality(p_ids) <> (select count(*) from public.discovery_banner)
     or (select count(distinct x) from unnest(p_ids) x) <> cardinality(p_ids)
     or exists (select 1 from unnest(p_ids) x where x not in (select id from public.discovery_banner)) then
    raise exception 'The list of banners changed while you were ordering it. Reload and try again'
      using errcode = '40001';
  end if;

  select jsonb_agg(id order by sort, created_at) into v_before from public.discovery_banner;

  update public.discovery_banner b
     set sort = o.ordinality * 10, updated_at = now(), updated_by = v_me
    from unnest(p_ids) with ordinality as o(id, ordinality)
   where b.id = o.id and b.sort is distinct from o.ordinality * 10;

  perform audit.log('staff'::public.actor_type, 'featured', 'discovery_banner.reordered',
    p_actor_id => v_me, p_target_type => 'discovery_banner', p_target_label => 'Discovery banners',
    p_before => jsonb_build_object('order', v_before),
    p_after => jsonb_build_object('order', to_jsonb(p_ids)));

  return jsonb_build_object('ok', true);
end;
$$;

/* Deletes the row; the console then removes its uploaded picture from Storage. */
create or replace function public.rpc_discovery_banner_delete(p_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me uuid := authz.staff_id();
  v_row public.discovery_banner;
begin
  if not authz.can_edit_discovery_banners() then
    raise exception 'Not allowed: changing Discovery banners needs full access to Featured slots'
      using errcode = '42501';
  end if;

  delete from public.discovery_banner where id = p_id returning * into v_row;
  if not found then
    raise exception 'That banner no longer exists' using errcode = 'P0002';
  end if;

  perform audit.log('staff'::public.actor_type, 'featured', 'discovery_banner.deleted',
    p_actor_id => v_me, p_target_type => 'discovery_banner', p_target_id => v_row.id,
    p_target_label => v_row.title, p_before => authz.discovery_banner_audit_json(v_row));

  return jsonb_build_object('ok', true, 'image_path', v_row.image_path);
end;
$$;

revoke all on function public.rpc_discovery_banner_save(uuid, jsonb) from public, anon;
revoke all on function public.rpc_discovery_banner_set_active(uuid, boolean) from public, anon;
revoke all on function public.rpc_discovery_banner_reorder(uuid[]) from public, anon;
revoke all on function public.rpc_discovery_banner_delete(uuid) from public, anon;
grant execute on function public.rpc_discovery_banner_save(uuid, jsonb) to authenticated, service_role;
grant execute on function public.rpc_discovery_banner_set_active(uuid, boolean) to authenticated, service_role;
grant execute on function public.rpc_discovery_banner_reorder(uuid[]) to authenticated, service_role;
grant execute on function public.rpc_discovery_banner_delete(uuid) to authenticated, service_role;

-- ═══════════════════════════════════════════ the ten cards Discovery showed until now

insert into public.discovery_banner (slug, title, description, action_label, accent, category_ids, builtin_image, sort)
values
  ('dinner-plans', 'Kenyan classics, shared',
   'Nyama choma, soft ugali and fresh kachumbari. Bring everyone to the table.', 'Find your feast',
   '#ffb244', array['restaurants-food', 'alcohol-beverages'], '01-restaurants-kenyan.webp', 10),
  ('everyday-finds', 'Fresh picks, close by',
   'Find the ingredients for the meal already on your mind.', 'Shop fresh picks',
   '#71d19a', array['groceries-essentials'], '02-groceries.webp', 20),
  ('something-new', 'Make everyday better',
   'Discover useful finds that make daily life feel a little easier.', 'Find your next favourite',
   '#9aabff', array['marketplace', 'tech-electronics'], '03-marketplace-tech.webp', 30),
  ('care-and-wellness', 'Feel good, every day',
   'Find everyday wellness essentials and small moments of care.', 'Explore feel-good finds',
   '#d3a1ff', array['pharmacy', 'wellness', 'beauty'], '04-health-wellness.webp', 40),
  ('personal-style', 'Style for everyone',
   'Happy family moments, dressed for whatever the day brings.', 'Find a family favourite',
   '#ffac8d', array['fashion-apparel'], '05-apparel-family.webp', 50),
  ('city-mobility', 'Your next trip, sorted',
   'Find an easy way to get there and make more of the day.', 'Plan your next trip',
   '#75d6e4', array['vehicle-rentals', 'airport-transfers'], '06-mobility-transfers.webp', 60),
  ('thoughtful-moments', 'Make someone smile',
   'Find flowers and thoughtful gifts for someone on your mind.', 'Choose a little something',
   '#ff91b1', array['flowers-gifts', 'experiences'], '07-flowers-gifts.webp', 70),
  ('more-time', 'Get your time back',
   'Hand off a home chore and make room for what matters.', 'Find home help',
   '#7ed8c8', array['laundry-cleaning', 'concierge-services'], '08-laundry-concierge.webp', 80),
  ('take-the-scenic-route', 'Kenya is calling',
   'Meet Maasai culture beneath Kilimanjaro’s morning light.', 'Imagine your safari',
   '#ffd16e', array['travel-tours'], '10-safari-kenya.webp', 90),
  ('local-experiences', 'A day to remember',
   'Make room for something new to do, see and remember.', 'Find an experience',
   '#ff9c72', array['experiences'], '09-experiences.webp', 100)
on conflict (slug) do nothing;
