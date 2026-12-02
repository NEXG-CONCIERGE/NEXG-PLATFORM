-- Grants tidy-up from the December 2026 security review.
--
-- A public function is executable by PUBLIC unless a migration takes that
-- away, so each grant below is removed from `public` as well as the named roles.

-- 1. Machine translations are stored by the website's server only
--    (apps/web/lib/i18n/translation-writer.ts).
revoke execute on function public.rpc_translations_put(text, jsonb) from public, anon, authenticated;
grant execute on function public.rpc_translations_put(text, jsonb) to service_role;

-- 2. Reached by signed-in merchants through fn_merchant_required_docs; not a
--    visitor's call.
revoke execute on function public.fn_merchant_onboarding_docs(uuid, text) from public, anon;
grant execute on function public.fn_merchant_onboarding_docs(uuid, text) to authenticated, service_role;

-- 3. A fixed search_path (advisor 0011). It reads no tables, so an empty path
--    changes nothing it does. cron_minute_tick keeps its own: it commits
--    between workers, and a function with a SET clause may not commit.
alter function public.fn_email_route_for(text) set search_path = '';

-- 4. The careers console views read as the caller, so the hr tables' own
--    row policies (job_read, application_read, offer_read, ...) decide what a
--    signed-in person sees, as they already do for the tables themselves.
alter view hr.console_jobs_v set (security_invoker = true);
alter view hr.console_applicants_v set (security_invoker = true);
alter view hr.console_metrics_v set (security_invoker = true);
alter view hr.console_badges_v set (security_invoker = true);

-- 5. The public API reads orders with the service role and meters the call
--    first; like rpc_order_place_api and rpc_order_cancel_api, the read is not
--    a signed-in user's call.
revoke execute on function public.rpc_order_read_api(text, uuid, integer, timestamptz, uuid) from public, anon, authenticated;
grant execute on function public.rpc_order_read_api(text, uuid, integer, timestamptz, uuid) to service_role;

-- 6. Phone codes. A wrong code is counted and answered with
--    {verified: false, error}, not raised: a raise undid the count with the
--    rest of the call. And an earlier draft on the same number is picked up
--    only when the code went by SMS; while no SMS sender is set the code is
--    shown on screen, which proves nothing about the number.
create or replace function public.rpc_merchant_verify_phone_code(p_merchant_id uuid, p_code text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  m public.merchant;
  v_caller uuid := (select auth.uid());
  v_earlier public.merchant;
  v_sms boolean;
begin
  m := public.fn_merchant_draft_for_write(p_merchant_id);

  if m.phone_verified_at is not null then
    return jsonb_build_object('verified', true, 'merchant_id', m.id);
  end if;

  if m.phone_code_hash is null or m.phone_code_expires_at < now() then
    raise exception 'That code has expired. Ask for a new one.'
      using errcode = 'no_data_found';
  end if;

  if m.phone_code_attempts >= 3 then
    raise exception 'Too many tries. Ask for a new code.' using errcode = 'check_violation';
  end if;

  if encode(extensions.digest(trim(p_code), 'sha256'), 'hex') <> m.phone_code_hash then
    update public.merchant
    set phone_code_attempts = phone_code_attempts + 1
    where id = m.id;
    return jsonb_build_object('verified', false, 'error', 'That code is not right.');
  end if;

  update public.merchant
  set phone_verified_at = now(),
      phone_code_hash = null,
      phone_code_expires_at = null
  where id = m.id;

  perform audit.log(
    p_actor_type => 'merchant_user'::public.actor_type,
    p_module => 'merchant',
    p_action => 'merchant.phone_verified',
    p_target_type => 'merchant',
    p_target_id => m.id
  );

  select exists (
    select 1 from public.setting
    where key = 'sms_provider' and scope = 'global'
      and value is not null and value <> 'null'::jsonb
  ) into v_sms;

  /*
   * Is there an earlier application on this number that got further? Only
   * an unsubmitted one, and only when the code went by SMS.
   */
  if m.onboarding_step <= 2 and v_sms then
    select * into v_earlier
    from public.merchant
    where contact_phone = m.contact_phone
      and id <> m.id
      and submitted_at is null
      and onboarding_step > m.onboarding_step
    order by onboarding_step desc, updated_at desc
    limit 1;
  end if;

  if v_earlier.id is not null then
    insert into public.merchant_user (merchant_id, user_id, role)
    values (v_earlier.id, v_caller, 'owner')
    on conflict (merchant_id, user_id) do nothing;

    update public.merchant
    set trading_name = m.trading_name,
        contact_name = coalesce(m.contact_name, contact_name),
        contact_email = coalesce(m.contact_email, contact_email),
        phone_verified_at = now()
    where id = v_earlier.id;

    delete from public.merchant where id = m.id;

    perform audit.log(
      p_actor_type => 'merchant_user'::public.actor_type,
      p_module => 'merchant',
      p_action => 'merchant.resumed',
      p_target_type => 'merchant',
      p_target_id => v_earlier.id,
      p_after => jsonb_build_object('via', 'verified_phone', 'discarded_stub', m.id)
    );

    return jsonb_build_object(
      'verified', true,
      'merchant_id', v_earlier.id,
      'resumed_step', v_earlier.onboarding_step
    );
  end if;

  return jsonb_build_object('verified', true, 'merchant_id', m.id);
end;
$function$;

create or replace function public.rpc_rider_verify_phone_code(p_rider_id uuid, p_code text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  r public.rider;
begin
  r := public.fn_rider_draft_for_write(p_rider_id);

  if r.phone_verified_at is not null then
    return jsonb_build_object('verified', true, 'rider_id', r.id);
  end if;

  if r.phone_code_hash is null or r.phone_code_expires_at < now() then
    raise exception 'That code has expired. Ask for a new one.' using errcode = 'no_data_found';
  end if;

  if r.phone_code_attempts >= 3 then
    raise exception 'Too many tries. Ask for a new code.' using errcode = 'check_violation';
  end if;

  if encode(extensions.digest(trim(p_code), 'sha256'), 'hex') <> r.phone_code_hash then
    update public.rider set phone_code_attempts = phone_code_attempts + 1 where id = r.id;
    return jsonb_build_object('verified', false, 'error', 'That code is not right.');
  end if;

  /* Deliberately does not set payout_msisdn (see 20260101004600). */
  update public.rider
  set phone_verified_at = now(),
      phone_code_hash = null,
      phone_code_expires_at = null
  where id = r.id;

  perform audit.log(
    p_actor_type => 'rider'::public.actor_type,
    p_module => 'rider',
    p_action => 'rider.phone_verified',
    p_target_type => 'rider',
    p_target_id => r.id
  );

  return jsonb_build_object('verified', true, 'rider_id', r.id);
end;
$function$;

-- 7. Outbound HTTP is for NexG's own functions, which run as their owner.
do $$
declare
  f regprocedure;
begin
  for f in
    select p.oid::regprocedure
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'net'
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f);
  end loop;
end
$$;
