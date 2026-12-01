-- The merchant gets its signed documents by email, for safe keeping.
--
-- Owner, 1 Dec 2026: "Once the admin completes the signing of the documents,
-- let them also be sent to merchant's email for safe keeping."
--
-- Until now the signed merchant agreement reached the merchant only inside
-- the "your business is live" email (20270131000500), and only once the
-- business was live; the signed Data Processing Agreement (20270327000100)
-- was never emailed. Now every document NexG staff sign is emailed, with the
-- signed PDF attached, as soon as the signing completes:
--
--   * merchant_signed_copy_email: one row per signed document (a signed
--     merchant agreement, or a DPA acceptance with its signed copy). The
--     unique document column is what stops a second email on a retry, a
--     second press or a reload: one email per signed version.
--   * Two triggers mark a document due (one small insert, status pending):
--     a signed agreement recorded, and a DPA acceptance getting its signed
--     copy. Nothing else happens inside the signing, so it can never be
--     slowed or stopped by the email.
--   * cron_merchant_signed_copy_emails, in the minute tick, writes and
--     queues the emails due. Documents signed together (going live signs the
--     agreement and then the DPA) go in one email: a merchant's documents
--     wait until none was signed in the last 20 seconds. A failure is kept on
--     the row (status error), where staff see it and can send it again.
--   * A signed agreement the "business is live" email already carries (it
--     was signed for a live business) is not sent twice: its row says
--     with_live_email. One signed while the business is not live yet goes
--     now, and the live email carries it again later with the congratulations.
--   * fn_merchant_signed_copies_queue writes the email (plain text, and the
--     parts of the house design in payload.content) and queues it through
--     fn_notify_enqueue as template partner_merchant_signed_documents
--     (Settings > Email routing: partner_updates; Settings > Notifications &
--     templates: "Signed documents"). The payload names each signed PDF and
--     its SHA-256; notify-dispatch reads them from the private bucket, checks
--     them and attaches them. notify-dispatch must be deployed with dpa/ paths
--     allowed (supabase/functions/notify-dispatch/email.ts) BEFORE this runs,
--     or a DPA email fails as "Not a file an email may attach".
--   * rpc_merchant_signed_copy_email: what staff see on the merchant page.
--   * rpc_merchant_signed_copy_email_resend: Send again, when it did not go
--     (skipped, failed after its retries, or never queued). Never after it
--     was sent.
--
-- Recipient: the merchant's own email, the business email it gave for
-- notices (the address the agreement and the DPA name); the owner's sign-in
-- email only when the business has none.
--
-- Documents signed before this runs are recorded as skipped ("signed before
-- these emails began"), or with_live_email when the live email went with it,
-- so nothing goes out of the blue; staff can press Send again.
--
-- Rollback:
--   re-create public.cron_minute_tick() from 20270366000100;
--   drop trigger merchant_agreement_signed_copy_email on public.merchant_agreement_signed;
--   drop trigger merchant_dpa_signed_copy_email on public.merchant_dpa_acceptance;
--   drop function public.rpc_merchant_signed_copy_email_resend(uuid, text, text),
--     public.rpc_merchant_signed_copy_email(uuid), public.cron_merchant_signed_copy_emails(),
--     public.fn_merchant_signed_copies_queue(uuid[], uuid, text),
--     public.fn_merchant_signed_copy_row(text, uuid),
--     public.tg_merchant_agreement_signed_copy_email(), public.tg_merchant_dpa_signed_copy_email();
--   drop table public.merchant_signed_copy_email;
--   delete from audit.action_registry where action in
--     ('merchant.signed_copies_emailed', 'merchant.signed_copies_resent');

-- ═══════════════════════════════════════════════════════════════ the record

create table if not exists public.merchant_signed_copy_email (
  id uuid primary key default gen_random_uuid(),
  merchant_id uuid not null references public.merchant (id) on delete cascade,
  agreement_signed_id uuid unique
    references public.merchant_agreement_signed (id) on delete cascade,
  dpa_acceptance_id uuid unique
    references public.merchant_dpa_acceptance (id) on delete cascade,
  /* pending: due, the minute job writes and queues it; queued: in the outbox
     (its own status says sent, waiting or failed); with_live_email: the
     "business is live" email carries it; skipped: not queued, and why;
     error: queuing it failed, and why. */
  status text not null
    check (status in ('pending', 'queued', 'with_live_email', 'skipped', 'error')),
  reason text check (reason is null or length(reason) <= 500),
  recipient text,
  recipient_source text check (recipient_source in ('business_email', 'owner_sign_in')),
  outbox_id uuid references public.notification_outbox (id) on delete set null,
  /* How many times it was queued: 0 for one never sent. */
  sends smallint not null default 0 check (sends between 0 and 50),
  first_at timestamptz not null default now(),
  last_at timestamptz not null default now(),
  /* Null when it went by itself; the staff member who pressed Send again. */
  last_by uuid references public.staff_user (id) on delete set null,
  check (num_nonnulls(agreement_signed_id, dpa_acceptance_id) = 1)
);
create index if not exists merchant_signed_copy_email_merchant_idx
  on public.merchant_signed_copy_email (merchant_id);
create index if not exists merchant_signed_copy_email_pending_idx
  on public.merchant_signed_copy_email (merchant_id, first_at) where status = 'pending';

comment on table public.merchant_signed_copy_email is
  'The email that sends the merchant each document NexG signed (merchant agreement, DPA), with the signed PDF attached, for safe keeping: one row per signed document, so it goes once. Read by staff through rpc_merchant_signed_copy_email.';

alter table public.merchant_signed_copy_email enable row level security;
revoke all on public.merchant_signed_copy_email from public, anon, authenticated;

/* Signed before this: on record, not sent (see the header). */
insert into public.merchant_signed_copy_email (merchant_id, agreement_signed_id, status, reason)
select g.merchant_id, g.id,
  case when e.status = 'queued' then 'with_live_email' else 'skipped' end,
  case when e.status = 'queued' then 'Attached to the “business is live” email.'
       else 'Signed before these emails began. Press Send again to send it now.' end
from public.merchant_agreement_signed g
left join public.merchant_live_email e on e.signed_id = g.id
on conflict do nothing;

insert into public.merchant_signed_copy_email (merchant_id, dpa_acceptance_id, status, reason)
select x.merchant_id, x.id, 'skipped',
  'Signed before these emails began. Press Send again to send it now.'
from public.merchant_dpa_acceptance x
where x.storage_path is not null
on conflict do nothing;

-- ═══════════════════════════════════════════════════════════ queuing it

/*
 * Writes and queues one email for the given rows, which must all be one
 * merchant's. The minute job (p_staff null) sends only rows still pending;
 * Send again (rpc_merchant_signed_copy_email_resend) passes the staff member
 * and may queue a row again only when the last one did not go. Returns what
 * happened.
 */
create or replace function public.fn_merchant_signed_copies_queue(
  p_ids uuid[],
  p_staff uuid default null,
  p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  r public.merchant_signed_copy_email;
  g public.merchant_agreement_signed;
  x public.merchant_dpa_acceptance;
  m public.merchant;
  a public.merchant_application;
  v_outbox public.notification_outbox;
  v_route public.email_route;
  v_base constant text := 'https://nexgapp.com';
  v_template constant text := 'partner_merchant_signed_documents';
  v_merchant uuid;
  v_send uuid[] := '{}';
  v_attachments jsonb := '[]'::jsonb;
  v_rows jsonb := '[]'::jsonb;
  v_lines text := '';
  v_labels text[] := '{}';
  v_with_live integer := 0;
  v_name text;
  v_slug text;
  v_first text;
  v_to text;
  v_source text;
  v_what text;
  v_docs text;
  v_subject text;
  v_intro text;
  v_body text;
  v_content jsonb;
  v_id uuid;
  v_status text;
  v_reason text;
begin
  if p_ids is null or cardinality(p_ids) = 0 then
    return jsonb_build_object('status', 'none');
  end if;
  if (select count(distinct e.merchant_id) from public.merchant_signed_copy_email e
      where e.id = any (p_ids)) > 1 then
    raise exception 'One merchant''s documents per email.' using errcode = '22023';
  end if;

  /* The rows, held to the end of the transaction, so the minute job and
     Send again can never both queue one. */
  for r in
    select e.* from public.merchant_signed_copy_email e
    where e.id = any (p_ids)
    order by e.agreement_signed_id is null, e.first_at, e.id
    for update
  loop
    v_merchant := r.merchant_id;
    if p_staff is null then
      continue when r.status <> 'pending';
    elsif r.status = 'pending' then
      raise exception 'The email is about to go out by itself. If it fails, send it again then.'
        using errcode = '55000';
    elsif r.status = 'queued' then
      select * into v_outbox from public.notification_outbox where id = r.outbox_id;
      if v_outbox.status = 'sent' then
        raise exception 'The email was sent on %. One email goes out per signed document.',
          to_char(v_outbox.sent_at at time zone 'Africa/Nairobi', 'DD Mon YYYY, HH24:MI')
          using errcode = '23505';
      elsif v_outbox.status = 'pending' or v_outbox.id is null then
        raise exception 'The email is still waiting to go out. Try again if it fails.'
          using errcode = '55000';
      end if;
    end if;

    if r.agreement_signed_id is not null then
      select * into g from public.merchant_agreement_signed where id = r.agreement_signed_id;
      /* Signed for a live business: the "business is live" email carries it. */
      if p_staff is null and exists (
        select 1 from public.merchant_live_email le
        where le.signed_id = g.id and le.status in ('pending', 'queued')) then
        update public.merchant_signed_copy_email
           set status = 'with_live_email', reason = 'Attached to the “business is live” email.',
               last_at = now()
         where id = r.id;
        v_with_live := v_with_live + 1;
        continue;
      end if;
      v_send := v_send || r.id;
      v_labels := v_labels || 'merchant agreement'::text;
      v_rows := v_rows || jsonb_build_array(jsonb_build_array('Merchant agreement', g.reference));
      v_lines := v_lines || '- Merchant agreement, reference ' || g.reference || E'\n';
      v_attachments := v_attachments || jsonb_build_array(jsonb_build_object(
        'bucket', 'merchant-agreements', 'path', g.storage_path,
        'kind', 'agreement', 'reference', g.reference,
        'sha256', g.sha256, 'bytes', g.bytes));
    else
      select * into x from public.merchant_dpa_acceptance where id = r.dpa_acceptance_id;
      if x.storage_path is null then
        continue;
      end if;
      v_send := v_send || r.id;
      v_labels := v_labels || 'data processing agreement'::text;
      v_rows := v_rows || jsonb_build_array(jsonb_build_array('Data processing agreement', x.reference));
      v_lines := v_lines || '- Data processing agreement, reference ' || x.reference || E'\n';
      v_attachments := v_attachments || jsonb_build_array(jsonb_build_object(
        'bucket', 'merchant-agreements', 'path', x.storage_path,
        'kind', 'dpa', 'reference', x.reference,
        'sha256', x.sha256, 'bytes', x.bytes));
    end if;
  end loop;

  if cardinality(v_send) = 0 then
    return jsonb_build_object('status', case when v_with_live > 0 then 'with_live_email' else 'already' end);
  end if;

  select * into m from public.merchant where id = v_merchant;
  select * into a from public.merchant_application where merchant_id = m.id;
  v_name := coalesce(nullif(btrim(m.trading_name), ''), nullif(btrim(m.legal_name), ''), 'Your business');
  v_slug := btrim(left(btrim(regexp_replace(v_name, '[^A-Za-z0-9]+', '-', 'g'), '-'), 60), '-');
  v_slug := coalesce(nullif(v_slug, ''), 'merchant');
  v_first := coalesce(
    nullif(btrim(a.payload #>> '{business,firstName}'), ''),
    nullif(split_part(btrim(coalesce(m.contact_name, '')), ' ', 1), ''));

  /* Named per business, so a merchant with several keeps them apart. */
  select coalesce(jsonb_agg(
           (f - 'kind' - 'reference') || jsonb_build_object('filename',
             case f ->> 'kind' when 'agreement' then 'NexG-merchant-agreement-'
                  else 'NexG-data-processing-agreement-' end
             || v_slug || '-' || (f ->> 'reference') || '.pdf')
           order by n), '[]'::jsonb)
    into v_attachments
  from jsonb_array_elements(v_attachments) with ordinality as e(f, n);

  -- Who it goes to: the business email for notices, else the owner's sign-in.
  v_to := nullif(btrim(public.fn_merchant_dpa_contact(m.id) ->> 'email'), '');
  v_source := case when v_to is not null then 'business_email' end;
  if v_to is null then
    select u.email into v_to
    from public.merchant_user mu
    join auth.users u on u.id = mu.user_id
    where mu.merchant_id = m.id and mu.role = 'owner'
      and coalesce(btrim(u.email), '') <> ''
    order by mu.created_at, mu.id
    limit 1;
    v_source := case when v_to is not null then 'owner_sign_in' end;
  end if;

  -- The words.
  v_what := case when cardinality(v_labels) = 1 then v_labels[1]
                 else array_to_string(v_labels[1:cardinality(v_labels) - 1], ', ')
                   || ' and ' || v_labels[cardinality(v_labels)] end;
  v_docs := case when a.merchant_id is not null then 'Business › Documents' else 'Documents' end;
  v_subject := case when cardinality(v_labels) = 1
                    then 'Your signed ' || v_what || ' with NexG'
                    else 'Your signed agreements with NexG' end;
  v_intro := 'NexG has signed the ' || v_what || ' that ' || v_name || ' accepted. '
    || case when cardinality(v_labels) = 1 then 'The signed copy is' else 'The signed copies are' end
    || ' attached to this email as '
    || case when cardinality(v_labels) = 1 then 'a PDF' else 'PDFs' end
    || ': keep ' || case when cardinality(v_labels) = 1 then 'it' else 'them' end
    || ' somewhere safe for your records.';

  v_body := 'Hi' || coalesce(' ' || v_first, '') || E',\n\n'
    || v_intro || E'\n\n'
    || v_lines || E'\n'
    || 'You can download '
    || case when cardinality(v_labels) = 1 then 'it' else 'them' end
    || ' again any time from ' || v_docs || E' in your dashboard:\n'
    || v_base || E'/merchant/documents\n\n'
    || E'Questions about these documents? Reply to this email.\n\n— NexG\n';

  v_content := jsonb_build_object(
    'title', v_subject,
    'greeting', 'Hi' || coalesce(' ' || v_first, '') || ',',
    'intro', v_intro,
    'rows', v_rows,
    'action', jsonb_build_object('label', 'Open your documents', 'url', v_base || '/merchant/documents'),
    'callout', jsonb_build_object(
      'title', 'Download ' || case when cardinality(v_labels) = 1 then 'it' else 'them' end
        || ' again any time',
      'body', 'Signed copies stay in ' || v_docs || ' in your dashboard.'),
    'closing', 'Questions about these documents? Reply to this email.',
    'preheader', 'Signed by NexG and attached as PDF, for your records.');

  -- Queue it, or say why not.
  select * into v_route from public.email_route er where er.key = public.fn_email_route_for(v_template);
  if m.deleted_at is not null then
    v_status := 'skipped';
    v_reason := 'The business was removed.';
  elsif v_to is null then
    v_status := 'skipped';
    v_reason := 'The business has no email or owner account to send it to.';
  elsif v_route.key is not null and not v_route.enabled then
    v_status := 'skipped';
    v_reason := 'Partner emails are switched off in Settings › Email routing ('
      || v_route.key || ').';
  else
    v_id := public.fn_notify_enqueue(
      p_channel => 'email',
      p_recipient => v_to,
      p_template => v_template,
      p_subject => v_subject,
      p_body => v_body,
      p_payload => jsonb_build_object(
        'kind', 'merchant.signed_documents',
        'merchant_id', m.id,
        'documents', v_rows,
        'content', v_content,
        'attachments', v_attachments),
      p_sensitive => false);
    v_status := case when v_id is null then 'skipped' else 'queued' end;
    v_reason := case when v_id is null then 'The email was not queued; see the notification log.' end;
  end if;

  update public.merchant_signed_copy_email
     set status = v_status,
         reason = v_reason,
         recipient = v_to,
         recipient_source = v_source,
         outbox_id = v_id,
         sends = case when v_id is null then sends else least(sends + 1, 50) end,
         last_at = now(),
         last_by = p_staff
   where id = any (v_send);

  perform audit.log(
    p_actor_type => (case when p_staff is null then 'system' else 'staff' end)::public.actor_type,
    p_actor_id => p_staff,
    p_module => 'merchants',
    p_action => case when p_staff is null then 'merchant.signed_copies_emailed'
                     else 'merchant.signed_copies_resent' end,
    p_target_type => 'merchant',
    p_target_id => m.id,
    p_after => jsonb_build_object('documents', v_rows, 'status', v_status,
      'reason', v_reason, 'recipient', v_source, 'outbox_id', v_id),
    p_reason => nullif(btrim(coalesce(p_reason, '')), ''),
    p_city_id => m.city_id);

  return jsonb_build_object('status', v_status, 'reason', v_reason, 'outbox_id', v_id,
    'recipient', v_source, 'documents', cardinality(v_send));
end;
$$;

revoke all on function public.fn_merchant_signed_copies_queue(uuid[], uuid, text)
  from public, anon, authenticated;
grant execute on function public.fn_merchant_signed_copies_queue(uuid[], uuid, text) to service_role;

/*
 * Every minute: each merchant's documents due, in one email, once none of
 * them was signed in the last 20 seconds (so an agreement and a DPA signed
 * one after the other travel together). One that fails is kept on its rows
 * (status error) for staff to see and send again, and never holds up the
 * others.
 */
create or replace function public.cron_merchant_signed_copy_emails()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
  v_status text;
  v_error text;
  v_done jsonb := '{}'::jsonb;
  v_failed integer := 0;
begin
  for r in
    select e.merchant_id, array_agg(e.id order by e.first_at, e.id) as ids
    from public.merchant_signed_copy_email e
    where e.status = 'pending'
    group by e.merchant_id
    having max(e.first_at) <= now() - interval '20 seconds'
    order by min(e.first_at)
    limit 50
  loop
    begin
      v_status := public.fn_merchant_signed_copies_queue(r.ids) ->> 'status';
      v_done := v_done || jsonb_build_object(v_status, coalesce((v_done ->> v_status)::integer, 0) + 1);
    exception when others then
      v_error := left(sqlerrm, 500);
      v_failed := v_failed + 1;
      raise warning 'The signed documents email for merchant % was not queued: %', r.merchant_id, v_error;
      begin
        update public.merchant_signed_copy_email
           set status = 'error', reason = v_error, last_at = now()
         where id = any (r.ids) and status = 'pending';
        perform audit.log(
          p_actor_type => 'system'::public.actor_type,
          p_module => 'merchants',
          p_action => 'merchant.signed_copies_emailed',
          p_target_type => 'merchant',
          p_target_id => r.merchant_id,
          p_after => jsonb_build_object('status', 'error', 'reason', v_error),
          p_severity => 'high'::public.audit_severity);
      exception when others then
        raise warning 'Recording that failure failed too: %', sqlerrm;
      end;
    end;
  end loop;
  return v_done || jsonb_build_object('failed', v_failed);
end;
$$;

revoke all on function public.cron_merchant_signed_copy_emails() from public, anon, authenticated;
grant execute on function public.cron_merchant_signed_copy_emails() to service_role;

-- ═══════════════════════════════════════════════════════════ what starts it

/* A signed agreement recorded: due. One small insert, so the signing is
   never held up by the email. */
create or replace function public.tg_merchant_agreement_signed_copy_email()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.merchant_signed_copy_email (merchant_id, agreement_signed_id, status)
  values (new.merchant_id, new.id, 'pending')
  on conflict do nothing;
  return null;
exception when others then
  raise warning 'The signed agreement % was not marked to email: %', new.id, sqlerrm;
  return null;
end;
$$;

revoke all on function public.tg_merchant_agreement_signed_copy_email() from public, anon, authenticated;

drop trigger if exists merchant_agreement_signed_copy_email on public.merchant_agreement_signed;
create trigger merchant_agreement_signed_copy_email
  after insert on public.merchant_agreement_signed
  for each row execute function public.tg_merchant_agreement_signed_copy_email();

/* A DPA acceptance getting its signed copy: due. */
create or replace function public.tg_merchant_dpa_signed_copy_email()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.merchant_signed_copy_email (merchant_id, dpa_acceptance_id, status)
  values (new.merchant_id, new.id, 'pending')
  on conflict do nothing;
  return null;
exception when others then
  raise warning 'The signed DPA % was not marked to email: %', new.id, sqlerrm;
  return null;
end;
$$;

revoke all on function public.tg_merchant_dpa_signed_copy_email() from public, anon, authenticated;

drop trigger if exists merchant_dpa_signed_copy_email on public.merchant_dpa_acceptance;
create trigger merchant_dpa_signed_copy_email
  after update of storage_path on public.merchant_dpa_acceptance
  for each row
  when (old.storage_path is null and new.storage_path is not null)
  execute function public.tg_merchant_dpa_signed_copy_email();

-- ══════════════════════════════════════════════════════════ for the console

/* The merchant's current signed agreement and latest signed DPA: the ids. */
create or replace function public.fn_merchant_signed_copy_docs(p_merchant_id uuid)
returns table (kind text, doc_id uuid, reference text)
language sql
stable
security definer
set search_path = ''
as $$
  select 'agreement', g.id, g.reference
  from public.merchant_agreement_signed g
  where g.acceptance_id = (public.fn_merchant_agreement_current_acceptance(p_merchant_id)).id
  union all
  (select 'dpa', x.id, x.reference
   from public.merchant_dpa_acceptance x
   where x.merchant_id = p_merchant_id and x.storage_path is not null
   order by x.copy_stored_at desc
   limit 1);
$$;

revoke all on function public.fn_merchant_signed_copy_docs(uuid) from public, anon, authenticated;
grant execute on function public.fn_merchant_signed_copy_docs(uuid) to service_role;

/* The row for a signed document, made (never sent) when there is none. */
create or replace function public.fn_merchant_signed_copy_row(p_kind text, p_doc_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_merchant uuid;
begin
  select e.id into v_id from public.merchant_signed_copy_email e
  where (p_kind = 'agreement' and e.agreement_signed_id = p_doc_id)
     or (p_kind = 'dpa' and e.dpa_acceptance_id = p_doc_id);
  if v_id is not null then
    return v_id;
  end if;
  if p_kind = 'agreement' then
    select g.merchant_id into v_merchant from public.merchant_agreement_signed g where g.id = p_doc_id;
  else
    select x.merchant_id into v_merchant from public.merchant_dpa_acceptance x
    where x.id = p_doc_id and x.storage_path is not null;
  end if;
  if v_merchant is null then
    raise exception 'That document is not signed.' using errcode = 'P0002';
  end if;
  insert into public.merchant_signed_copy_email (merchant_id, agreement_signed_id, dpa_acceptance_id,
    status, reason)
  values (v_merchant, case when p_kind = 'agreement' then p_doc_id end,
    case when p_kind = 'dpa' then p_doc_id end, 'skipped', 'Not sent yet.')
  on conflict do nothing
  returning id into v_id;
  if v_id is null then
    select e.id into v_id from public.merchant_signed_copy_email e
    where e.agreement_signed_id = p_doc_id or e.dpa_acceptance_id = p_doc_id;
  end if;
  return v_id;
end;
$$;

revoke all on function public.fn_merchant_signed_copy_row(text, uuid) from public, anon, authenticated;
grant execute on function public.fn_merchant_signed_copy_row(text, uuid) to service_role;

/*
 * Where each signed document's email stands, for the merchant page:
 * { agreement: {...} | null, dpa: {...} | null }, each with its state
 * (waiting, sent, failed, skipped, error, with_live_email, not_queued),
 * when, to whom (masked) and whether Send again is open.
 */
create or replace function public.rpc_merchant_signed_copy_email(p_merchant_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  m public.merchant;
  d record;
  e public.merchant_signed_copy_email;
  o public.notification_outbox;
  v_state text;
  v_out jsonb := jsonb_build_object('agreement', null, 'dpa', null);
begin
  if authz.staff_id() is null or not authz.merchant_application_staff(p_merchant_id) then
    raise exception 'Merchant staff only.' using errcode = '42501';
  end if;
  select * into m from public.merchant where id = p_merchant_id;
  if m.id is null then
    raise exception 'Merchant not found.' using errcode = 'P0002';
  end if;

  for d in select * from public.fn_merchant_signed_copy_docs(p_merchant_id) loop
    e := null;
    o := null;
    select * into e from public.merchant_signed_copy_email s
    where (d.kind = 'agreement' and s.agreement_signed_id = d.doc_id)
       or (d.kind = 'dpa' and s.dpa_acceptance_id = d.doc_id);
    if e.outbox_id is not null then
      select * into o from public.notification_outbox where id = e.outbox_id;
    end if;
    v_state := case
      when e.id is null then 'not_queued'
      when e.status = 'pending' then 'waiting'
      when e.status <> 'queued' then e.status
      when o.status = 'sent' then 'sent'
      when o.status = 'pending' or o.id is null then 'waiting'
      else 'failed'
    end;
    v_out := v_out || jsonb_build_object(d.kind, jsonb_build_object(
      'state', v_state,
      'reference', d.reference,
      'recipient', case
        when e.recipient is null then null
        when position('@' in e.recipient) > 1
          then left(e.recipient, 1) || '•••@' || split_part(e.recipient, '@', 2)
        else '•••' end,
      'recipient_source', e.recipient_source,
      'reason', e.reason,
      'queued_at', e.last_at,
      'sent_at', o.sent_at,
      'attempts', o.attempts,
      'last_error', o.last_error,
      'sends', coalesce(e.sends, 0),
      'can_resend', m.deleted_at is null
        and v_state in ('not_queued', 'skipped', 'error', 'failed', 'with_live_email')));
  end loop;
  return v_out;
end;
$$;

/* Send again: one signed document, for merchant staff. */
create or replace function public.rpc_merchant_signed_copy_email_resend(
  p_merchant_id uuid,
  p_document text,
  p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_staff uuid := authz.staff_id();
  v_doc uuid;
begin
  if v_staff is null or not authz.merchant_application_staff(p_merchant_id) then
    raise exception 'Merchant staff only.' using errcode = '42501';
  end if;
  if p_document is null or p_document not in ('agreement', 'dpa') then
    raise exception 'Say which document: agreement or dpa.' using errcode = '22023';
  end if;
  select d.doc_id into v_doc from public.fn_merchant_signed_copy_docs(p_merchant_id) d
  where d.kind = p_document;
  if v_doc is null then
    raise exception '%', case when p_document = 'agreement'
      then 'The merchant agreement is not signed yet. Issue the signed agreement first.'
      else 'The data processing agreement is not signed yet. Issue the signed DPA first.' end
      using errcode = '55000';
  end if;
  /* Who asked is recorded by the queuing (merchant.signed_copies_resent). */
  return public.fn_merchant_signed_copies_queue(
    array[public.fn_merchant_signed_copy_row(p_document, v_doc)], v_staff, p_reason);
end;
$$;

revoke all on function public.rpc_merchant_signed_copy_email(uuid),
  public.rpc_merchant_signed_copy_email_resend(uuid, text, text) from public, anon;
grant execute on function public.rpc_merchant_signed_copy_email(uuid),
  public.rpc_merchant_signed_copy_email_resend(uuid, text, text) to authenticated, service_role;

alter function public.rpc_merchant_signed_copy_email_resend(uuid, text, text)
  set statement_timeout = '5s';

-- ══════════════════════════════════════════════════════════ the minute tick

/* 20270366000100, with the signed documents emails after the live emails
   (so an agreement the live email carries is seen as carried). */
create or replace procedure public.cron_minute_tick()
language plpgsql
as $$
declare
  v_failed text[] := '{}';
begin
  begin
    perform public.cron_payments_worker();
  exception when others then
    v_failed := v_failed || ('cron_payments_worker: ' || sqlerrm);
  end;
  commit;

  begin
    perform public.cron_notify_dispatch();
  exception when others then
    v_failed := v_failed || ('cron_notify_dispatch: ' || sqlerrm);
  end;
  commit;

  begin
    perform public.cron_comms_tick();
  exception when others then
    v_failed := v_failed || ('cron_comms_tick: ' || sqlerrm);
  end;
  commit;

  begin
    perform public.cron_push_dispatch();
  exception when others then
    v_failed := v_failed || ('cron_push_dispatch: ' || sqlerrm);
  end;
  commit;

  begin
    perform public.fn_api_webhook_dispatch();
  exception when others then
    v_failed := v_failed || ('fn_api_webhook_dispatch: ' || sqlerrm);
  end;
  commit;

  begin
    perform public.fn_stay_release_expired_holds();
  exception when others then
    v_failed := v_failed || ('fn_stay_release_expired_holds: ' || sqlerrm);
  end;
  commit;

  begin
    perform public.cron_merchant_live_emails();
  exception when others then
    v_failed := v_failed || ('cron_merchant_live_emails: ' || sqlerrm);
  end;
  commit;

  begin
    perform public.cron_merchant_signed_copy_emails();
  exception when others then
    v_failed := v_failed || ('cron_merchant_signed_copy_emails: ' || sqlerrm);
  end;
  commit;

  begin
    delete from dispatch.maps_rider_share
     where lease_expires_at <= clock_timestamp() or expires_at <= clock_timestamp();
  exception when others then
    v_failed := v_failed || ('maps rider sharing expiry: ' || sqlerrm);
  end;
  commit;

  begin
    perform public.cron_review_shop_orders();
  exception when others then
    v_failed := v_failed || ('cron_review_shop_orders: ' || sqlerrm);
  end;
  commit;

  begin
    perform public.cron_cinema_worker();
  exception when others then
    v_failed := v_failed || ('cron_cinema_worker: ' || sqlerrm);
  end;
  commit;

  if cardinality(v_failed) > 0 then
    raise exception 'minute-tick: % of 11 workers failed: %',
      cardinality(v_failed), array_to_string(v_failed, '; ');
  end if;
end;
$$;

comment on procedure public.cron_minute_tick() is
  'The every-minute workers, one after another on one connection, each committed on its own (speed, 30 Nov 2026; signed documents emails 1 Dec 2026). Scheduled as cron job minute-tick.';

revoke all on procedure public.cron_minute_tick() from public, anon, authenticated;
grant execute on procedure public.cron_minute_tick() to service_role;

-- ═══════════════════════════════════════════════════════════════ audit

insert into audit.action_registry
  (action, module, default_severity, needs_review, two_person, money, pii_fields, description)
values
  ('merchant.signed_copies_emailed', 'merchants', 'info', false, false, false, '{}',
   'The merchant was emailed the documents NexG signed (merchant agreement, DPA) with the signed PDFs attached; or why not'),
  ('merchant.signed_copies_resent', 'merchants', 'notice', false, false, false, '{}',
   'Staff sent a signed document''s email again after it did not go')
on conflict (action) do nothing;
