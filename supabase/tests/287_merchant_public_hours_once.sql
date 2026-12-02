-- merchant_public works out today's hours once per merchant (20270386000200),
-- with the same columns and the same answers as before.

begin;
create extension if not exists pgtap with schema extensions;
select plan(6);

insert into public.merchant (id, legal_name, trading_name, category, contact_name,
                             contact_phone, contact_email, city_id, status,
                             explore_visible, accepting_orders, went_live_at)
values
  ('c2870000-0000-4000-8000-00000000000a','[Legal 287a] Ltd','[Shop 287a]','restaurant',
   '[Contact]','+254700002871','shop287a@example.test',
   (select id from public.city where slug = 'nairobi'),'live', true, true, now() - interval '30 days'),
  ('c2870000-0000-4000-8000-00000000000b','[Legal 287b] Ltd','[Shop 287b]','restaurant',
   '[Contact]','+254700002872','shop287b@example.test',
   (select id from public.city where slug = 'nairobi'),'live', true, true, now() - interval '30 days');
insert into public.merchant_branch (merchant_id, name, address_text, is_primary)
values ('c2870000-0000-4000-8000-00000000000a','Main','[Address]', true),
       ('c2870000-0000-4000-8000-00000000000b','Main','[Address]', true);
insert into public.merchant_hours (merchant_id, day_of_week, opens, closes)
select 'c2870000-0000-4000-8000-00000000000a', d, '08:00', '17:00' from generate_series(0, 6) d;

select is(
  (select (length(d) - length(replace(d, 'fn_merchant_effective_hours', '')))
          / length('fn_merchant_effective_hours')
     from pg_get_viewdef('public.merchant_public'::regclass) d),
  1,
  'The view calls the hours function once.');

select results_eq(
  $$ select attname::text collate "default", format_type(atttypid, atttypmod)
       from pg_attribute
      where attrelid = 'public.merchant_public'::regclass and attnum > 0 and not attisdropped
      order by attnum $$,
  $$ values ('id', 'uuid'), ('trading_name', 'text'), ('category', 'merchant_category'),
            ('category_other', 'text'), ('cover_photo_path', 'text'), ('featured', 'boolean'),
            ('city_slug', 'text'), ('city_name', 'text'), ('branch_name', 'text'),
            ('branch_address', 'text'), ('branch_latitude', 'double precision'),
            ('branch_longitude', 'double precision'), ('listed_at', 'timestamp with time zone'),
            ('explore_visible', 'boolean'), ('concierge_pick', 'boolean'),
            ('accepting_orders', 'boolean'), ('busy_mode_until', 'timestamp with time zone'),
            ('closed_early_at', 'timestamp with time zone'), ('pay_on_delivery_enabled', 'boolean'),
            ('pay_on_delivery_cap_kes', 'integer'), ('prep_minutes', 'integer'),
            ('parent_merchant_id', 'uuid'), ('opens_today', 'time without time zone'),
            ('closes_today', 'time without time zone'), ('closed_today', 'boolean'),
            ('health_badge', 'text'), ('subcategory', 'text'), ('zone_id', 'uuid'),
            ('category_key', 'text'), ('min_order_kes', 'integer'), ('public_answers', 'jsonb'),
            ('rating_count', 'integer'), ('rating_avg', 'numeric'), ('is_test', 'boolean'),
            ('short_description', 'text') $$,
  'The same 35 columns, names, types and order, so the views built on it are untouched.');

select is(
  (select opens_today from public.merchant_public where id = 'c2870000-0000-4000-8000-00000000000a'),
  '08:00'::time,
  'A merchant with weekly hours shows them for today.');

select is(
  (select row(p.opens_today, p.closes_today, p.closed_today)::text
     from public.merchant_public p
    where p.id = 'c2870000-0000-4000-8000-00000000000a'),
  (select row(h.opens, h.closes, h.closed)::text
     from public.fn_merchant_effective_hours(
            'c2870000-0000-4000-8000-00000000000a',
            (select b.id from public.merchant_branch b
              where b.merchant_id = 'c2870000-0000-4000-8000-00000000000a' and b.is_primary),
            current_date) h),
  'The three columns are the function''s one answer for today.');

select is(
  (select row(opens_today, closes_today, closed_today)::text
     from public.merchant_public where id = 'c2870000-0000-4000-8000-00000000000b'),
  '(,,)',
  'A merchant with no hours is still listed, with the three columns empty.');

select is(
  (select count(*)::int from public.merchant_public
    where id in ('c2870000-0000-4000-8000-00000000000a', 'c2870000-0000-4000-8000-00000000000b')),
  2,
  'One row per merchant.');

select * from finish();
rollback;
