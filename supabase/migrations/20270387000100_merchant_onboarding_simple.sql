-- Simple merchant onboarding (owner, 3 Dec 2026).
--
-- "Once a merchant has registered and has access, he/she should be able to
-- fill every other thing and upload all the necessary documents, then once
-- [staff] sign the merchant agreement and DPA and approve the merchant, the
-- merchant goes live."
--
-- 1. Access on registration. Sending the registration (rpc_merchant_application_submit)
--    now approves the application at once, so the merchant gets its workspace
--    without waiting for staff. Everything that keys on an approved application
--    (workspace access, the operational row checks, the booking bootstrap) is
--    unchanged; only who approves it, and when, changes. Staff no longer
--    review applications before access. Applications already waiting
--    (pending, current revision) are given access by this migration, which
--    sends their owners the "workspace ready" notice and email.
--
-- 2. Going live needs both signed copies. fn_merchant_go_live_missing gains two
--    NexG items: the signed merchant agreement and the signed DPA for the
--    current versions. rpc_merchant_go_live already refuses while the list has
--    anything in it, so a business can no longer go live unsigned. The
--    console's one final button signs both and takes the business live.
--
-- 3. The approval notice now says the workspace is ready and what comes next.
--
-- Nothing else changes: the congratulations email (merchant_live_email) and the
-- signed-copies email still fire from the same signed rows and status change.
--
-- Rollback: re-run fn_merchant_go_live_missing and
-- tg_merchant_application_approved_notice from 20270327000100 and
-- 20270124000100; drop trigger merchant_application_access_on_submit and
-- function tg_merchant_application_access_on_submit. Applications approved by
-- section 4 stay approved.

-- ------------------------------------------------------------ 1. access on registration

create or replace function public.tg_merchant_application_access_on_submit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  /* A sent registration at its current revision: the workspace opens now.
     Staff approve the business itself at the end, by signing and going live. */
  if new.review_state = 'pending'
     and new.submitted_revision is not null
     and new.submitted_revision = new.revision then
    new.review_state := 'approved';
    new.approved_revision := new.revision;
    new.review_reason := null;
    new.reviewed_by := null;
    new.reviewed_at := now();
    perform audit.log(
      p_actor_type => 'system'::public.actor_type,
      p_module => 'merchant',
      p_action => 'merchant.application_reviewed',
      p_target_type => 'merchant',
      p_target_id => new.merchant_id,
      p_after => jsonb_build_object('revision', new.revision, 'decision', 'approved',
                                    'by', 'registration'),
      p_reason => 'Workspace access on registration (20270387000100)');
  end if;
  return new;
end;
$$;

revoke all on function public.tg_merchant_application_access_on_submit() from public, anon, authenticated;

drop trigger if exists merchant_application_access_on_submit on public.merchant_application;
create trigger merchant_application_access_on_submit
  before update on public.merchant_application
  for each row execute function public.tg_merchant_application_access_on_submit();

-- ------------------------------------------------------------ 2. the go-live list

-- fn_merchant_go_live_missing: 20270327000100, plus the two signed copies, and
-- the registration is the merchant's own step now.
create or replace function public.fn_merchant_go_live_missing(p_merchant_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  m public.merchant;
  a public.merchant_application;
  v_items jsonb := '[]'::jsonb;
  v_category text;
  v_details int;
  v_agreement public.merchant_agreement;
  v_dpa_version text;
  v_to_upload int;
  v_to_check int;
begin
  select * into m from public.merchant where id = p_merchant_id;
  if m.id is null then
    return null;
  end if;
  select * into a from public.merchant_application where merchant_id = p_merchant_id;

  if a.merchant_id is not null then
    if not (a.review_state = 'approved' and a.approved_revision = a.revision
            and a.submitted_revision = a.revision) then
      v_items := v_items || jsonb_build_object('key', 'application', 'who', 'merchant',
        'label', 'Send your registration');
    end if;

    v_category := public.fn_merchant_onboarding_category(p_merchant_id);
    v_details := jsonb_array_length(public.fn_merchant_onboarding_missing_for(
      v_category,
      coalesce((select oa.answers from public.merchant_onboarding_answer oa
                where oa.merchant_id = p_merchant_id), '{}'::jsonb)));
    if v_details > 0 then
      v_items := v_items || jsonb_build_object('key', 'onboarding_details', 'who', 'merchant',
        'label', 'Onboarding details', 'count', v_details);
    end if;

    if not exists (
      select 1 from public.merchant_agreement_party p
      where p.merchant_id = p_merchant_id
        and nullif(trim(coalesce(p.registration_number, '')), '') is not null
    ) then
      v_items := v_items || jsonb_build_object('key', 'agreement_details', 'who', 'merchant',
        'label', 'Your details for the agreement');
    end if;

    v_agreement := public.fn_merchant_agreement_for_category(public.fn_merchant_agreement_category(p_merchant_id));
    if v_agreement.id is not null and not exists (
      select 1 from public.merchant_agreement_acceptance x
      where x.merchant_id = p_merchant_id and x.agreement_id = v_agreement.id
        and x.version = v_agreement.version
    ) then
      v_items := v_items || jsonb_build_object('key', 'agreement', 'who', 'merchant',
        'label', 'Read and accept the merchant agreement');
    end if;

    /* The Data Processing Agreement (20270327000100): the current version. */
    v_dpa_version := (public.fn_merchant_dpa_current_version()).version;
    if not exists (
      select 1 from public.merchant_dpa_acceptance x
      where x.merchant_id = p_merchant_id and x.version = v_dpa_version
    ) then
      v_items := v_items || jsonb_build_object('key', 'dpa', 'who', 'merchant',
        'label', 'Read and accept the data processing agreement');
    end if;
  end if;

  if not exists (select 1 from public.merchant_branch b
                 where b.merchant_id = p_merchant_id and b.is_primary) then
    v_items := v_items || jsonb_build_object('key', 'branch', 'who', 'merchant',
      'label', 'Your business location');
  elsif not exists (select 1 from public.merchant_branch b
                     where b.merchant_id = p_merchant_id and b.is_primary and b.deleted_at is null
                       and b.latitude is not null and b.longitude is not null and b.zone_id is not null) then
    /* Without its pin a shop is on no map and in no area (22 Nov 2026). */
    v_items := v_items || jsonb_build_object('key', 'branch_pin', 'who', 'merchant',
      'label', 'Put your main location on the map, inside an area NexG serves');
  end if;

  /* Hours: the rows the shop page, "Open now" and checkout read. */
  if not exists (select 1 from public.merchant_hours h where h.merchant_id = p_merchant_id) then
    v_items := v_items || jsonb_build_object('key', 'hours', 'who', 'merchant',
      'label', 'Your opening hours');
  end if;

  /* An essential required document is the merchant's to do while it has no current
     upload or the last one was rejected or expired; NexG's while it waits to
     be checked. */
  select
    count(*) filter (where d.status is null or d.status in ('rejected', 'expired')),
    count(*) filter (where d.status = 'uploaded')
  into v_to_upload, v_to_check
  from public.fn_merchant_required_docs(p_merchant_id) q
  left join lateral (
    select doc.status::text as status
    from public.document doc
    where doc.owner_type = 'merchant' and doc.owner_id = p_merchant_id
      and doc.requirement_id = q.id and doc.superseded_at is null
    order by doc.created_at desc
    limit 1
  ) d on true
  where q.essential;

  if v_to_upload > 0 then
    v_items := v_items || jsonb_build_object('key', 'documents', 'who', 'merchant',
      'label', 'Documents to upload', 'count', v_to_upload);
  end if;
  if v_to_check > 0 then
    v_items := v_items || jsonb_build_object('key', 'documents_review', 'who', 'nexg',
      'label', 'NexG checks your documents', 'count', v_to_check);
  end if;

  /* The signed copies (3 Dec 2026): NexG signs the merchant agreement and the
     DPA before the business goes live. */
  if a.merchant_id is not null then
    if v_agreement.id is not null and not exists (
      select 1 from public.merchant_agreement_signed s
      where s.merchant_id = p_merchant_id and s.agreement_id = v_agreement.id
        and s.version = v_agreement.version
    ) then
      v_items := v_items || jsonb_build_object('key', 'agreement_signed', 'who', 'nexg',
        'label', 'NexG signs your merchant agreement');
    end if;
    if not exists (
      select 1 from public.merchant_dpa_acceptance x
      where x.merchant_id = p_merchant_id and x.version = v_dpa_version
        and x.storage_path is not null
    ) then
      v_items := v_items || jsonb_build_object('key', 'dpa_signed', 'who', 'nexg',
        'label', 'NexG signs your data processing agreement');
    end if;
  end if;

  return v_items;
end;
$$;

revoke all on function public.fn_merchant_go_live_missing(uuid) from public, anon, authenticated;
grant execute on function public.fn_merchant_go_live_missing(uuid) to service_role;

-- ------------------------------------------------------------ 3. the notice

create or replace function public.tg_merchant_application_approved_notice()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  u record;
  v_name text;
begin
  if new.review_state = 'approved' and old.review_state is distinct from 'approved'
     and old.approved_revision is null then
    select coalesce(m.trading_name, m.legal_name) into v_name
    from public.merchant m where m.id = new.merchant_id;
    for u in
      select mu.user_id from public.merchant_user mu
      where mu.merchant_id = new.merchant_id and mu.role in ('owner', 'manager')
    loop
      begin
        perform public.fn_notify_user(
          p_user_id => u.user_id, p_kind => 'merchant.application_approved',
          p_title => format('%s: your NexG workspace is ready', coalesce(v_name, 'Your business')),
          p_body => 'Welcome to NexG. Finish setting up in your dashboard: your business details, '
                    || 'location and hours, what you sell, payout details, the merchant agreement, '
                    || 'the data processing agreement and your documents. Then NexG checks your '
                    || 'documents, signs both agreements and approves you, and you go live.',
          p_href => '/merchant', p_tone => 'good'::public.notification_tone,
          p_object_type => 'merchant', p_object_id => new.merchant_id,
          p_tag => 'merchant-approved:' || new.merchant_id::text);
      exception when others then
        raise warning 'Approval notice for merchant % failed: %', new.merchant_id, sqlerrm;
      end;
    end loop;
  end if;
  return null;
end;
$$;

revoke all on function public.tg_merchant_application_approved_notice() from public, anon, authenticated;

-- ------------------------------------------------------------ 4. registrations already waiting

/* Firing the trigger above: a pending row at its current revision is set to
   pending again, and the trigger opens its workspace (with its audit event and
   the owner's notice). */
update public.merchant_application
set review_state = 'pending'
where review_state = 'pending'
  and submitted_revision is not null
  and submitted_revision = revision;
