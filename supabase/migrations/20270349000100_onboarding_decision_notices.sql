-- Onboarding notices and a second chance for declined hosts (2026-11-29).
--
-- 1. A merchant whose application is rejected or sent back for changes gets a
--    bell and an email. Until now only approval told them anything.
-- 2. Verification > "Send back documents" queued a notification row with no
--    recipient, which nobody ever received. It now tells the owner and
--    managers which documents to replace and why.
-- 3. A host whose application was declined can apply again from the host
--    workspace. The account goes back to "documents needed"; submitting puts
--    it in Pending for staff, who decide again.

-- ------------------------------------------------------------ 1. decisions

create or replace function public.tg_merchant_application_decision_notice()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  u record;
  v_name text;
  v_reason text := nullif(trim(coalesce(new.review_reason, '')), '');
begin
  if new.review_state not in ('changes_requested', 'rejected')
     or new.review_state is not distinct from old.review_state then
    return null;
  end if;

  select coalesce(nullif(trim(m.trading_name), ''), nullif(trim(m.legal_name), ''), 'Your business')
    into v_name
  from public.merchant m where m.id = new.merchant_id;

  for u in
    select mu.user_id from public.merchant_user mu
    where mu.merchant_id = new.merchant_id and mu.role in ('owner', 'manager')
  loop
    begin
      if new.review_state = 'changes_requested' then
        perform public.fn_notify_user(
          p_user_id => u.user_id, p_kind => 'merchant.application_changes_requested',
          p_title => format('%s: a few changes before we approve', v_name),
          p_body => coalesce('What to change: ' || v_reason || E'\n\n', '')
                    || 'Open your application, make the changes and submit it again.',
          p_href => '/merchant', p_tone => 'warning'::public.notification_tone,
          p_object_type => 'merchant', p_object_id => new.merchant_id,
          p_tag => 'merchant-decision:' || new.merchant_id::text);
      else
        perform public.fn_notify_user(
          p_user_id => u.user_id, p_kind => 'merchant.application_rejected',
          p_title => format('%s was not approved', v_name),
          p_body => coalesce('Why: ' || v_reason || E'\n\n', '')
                    || 'If you think this is a mistake, reply to this email or contact NexG support.',
          p_href => '/merchants/decision', p_tone => 'urgent'::public.notification_tone,
          p_object_type => 'merchant', p_object_id => new.merchant_id,
          p_tag => 'merchant-decision:' || new.merchant_id::text);
      end if;
    exception when others then
      raise warning 'Decision notice for merchant % failed: %', new.merchant_id, sqlerrm;
    end;
  end loop;
  return null;
end;
$$;

revoke all on function public.tg_merchant_application_decision_notice() from public, anon, authenticated;

drop trigger if exists merchant_application_decision_notice on public.merchant_application;
create trigger merchant_application_decision_notice
  after update of review_state on public.merchant_application
  for each row execute function public.tg_merchant_application_decision_notice();

-- ------------------------------------------------------------ 2. documents sent back

create or replace function public.rpc_merchant_return_to_applicant(p_merchant_id uuid, p_reasons jsonb)
returns public.merchant
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_merchant public.merchant;
  v_doc record;
  v_lines text := '';
  v_count integer := 0;
  v_name text;
  u record;
begin
  if not authz.works_merchant(p_merchant_id) then
    raise exception 'Not your merchant.' using errcode = 'insufficient_privilege';
  end if;
  if jsonb_typeof(p_reasons) <> 'object' or p_reasons = '{}'::jsonb then
    raise exception 'Say what needs fixing. They read this.'
      using errcode = 'check_violation';
  end if;

  /* Reject the named documents, each with its own reason. */
  for v_doc in select key as document_id, value #>> '{}' as reason from jsonb_each(p_reasons)
  loop
    if coalesce(trim(v_doc.reason), '') = '' then
      raise exception 'Every document you send back needs a reason.'
        using errcode = 'check_violation';
    end if;
    update public.document
    set status = 'rejected', rejection_reason = v_doc.reason,
        reviewed_by = authz.staff_id(), reviewed_at = now()
    where id = v_doc.document_id::uuid and owner_id = p_merchant_id;
    if found then
      v_count := v_count + 1;
      v_lines := v_lines || E'\n- ' || trim(v_doc.reason);
    end if;
  end loop;

  update public.merchant
  set status = 'documents_pending', status_reason = 'Returned for changes'
  where id = p_merchant_id
  returning * into v_merchant;

  update public.merchant_review
  set finished_at = now(), outcome = 'returned'
  where merchant_id = p_merchant_id and finished_at is null;

  /* Tell the people who can upload, instead of a row with no recipient. */
  v_name := coalesce(nullif(trim(v_merchant.trading_name), ''),
                     nullif(trim(v_merchant.legal_name), ''), 'Your business');
  for u in
    select mu.user_id from public.merchant_user mu
    where mu.merchant_id = p_merchant_id and mu.role in ('owner', 'manager') and v_count > 0
  loop
    begin
      perform public.fn_notify_user(
        p_user_id => u.user_id, p_kind => 'merchant.documents_returned',
        p_title => format('%s: %s to upload again', v_name,
                          case when v_count = 1 then 'a document' else v_count || ' documents' end),
        p_body => 'NexG checked your documents and needs new copies:' || v_lines
                  || E'\n\nUpload them under Business > Documents and we will check them again.',
        p_href => '/merchant/business?tab=documents', p_tone => 'warning'::public.notification_tone,
        p_object_type => 'merchant', p_object_id => p_merchant_id,
        p_tag => 'merchant-documents-returned:' || p_merchant_id::text);
    exception when others then
      raise warning 'Returned-documents notice for merchant % failed: %', p_merchant_id, sqlerrm;
    end;
  end loop;

  perform audit.log('staff'::public.actor_type, 'merchants', 'merchant.returned',
    p_target_type => 'merchant', p_target_id => p_merchant_id,
    p_city_id => v_merchant.city_id, p_after => p_reasons);

  return v_merchant;
end;
$$;

-- ------------------------------------------------------------ emails for the three

insert into public.notification_email_kind (kind, enabled, note) values
  ('merchant.application_changes_requested', true, 'Staff asked for changes to a merchant application'),
  ('merchant.application_rejected', true, 'Staff rejected a merchant application'),
  ('merchant.documents_returned', true, 'Staff sent merchant documents back for new copies')
on conflict (kind) do nothing;

-- ------------------------------------------------------------ 3. declined host applies again

create or replace function public.rpc_host_reapply(p_host_id uuid)
returns public.host_status
language plpgsql
security definer
set search_path = ''
set statement_timeout = '5s'
set lock_timeout = '2s'
as $$
declare
  v_uid uuid := auth.uid();
  v_host public.host;
begin
  if not exists (
    select 1 from public.host_user member
    where member.host_id = p_host_id and member.user_id = v_uid and member.role = 'owner'
  ) then
    raise exception 'Only the account owner can apply again.' using errcode = '42501';
  end if;

  select * into v_host from public.host where id = p_host_id for update;
  /* Only a declined application: never a host that was live and then offboarded. */
  if v_host.status <> 'offboarded' or v_host.rejected_at is null or v_host.went_live_at is not null then
    raise exception 'This account cannot apply again.' using errcode = '22023';
  end if;

  update public.host
  set status = 'applied', submitted_at = null, verification_submitted_at = null,
      updated_at = now()
  where id = p_host_id
  returning * into v_host;

  perform audit.log('host_user'::public.actor_type, 'hotels', 'host.reapplied',
    p_actor_id => v_uid, p_target_type => 'host', p_target_id => p_host_id,
    p_city_id => v_host.city_id);
  return v_host.status;
end;
$$;

revoke all on function public.rpc_host_reapply(uuid) from public, anon;
grant execute on function public.rpc_host_reapply(uuid) to authenticated;
