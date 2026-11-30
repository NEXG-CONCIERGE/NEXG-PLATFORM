-- Supabase owns the Finance journal. Aureus receives the same balanced postings.
-- The trigger starts the feed at deployment. Existing ledger history stays outside it.
create table ledger.aureus_delivery (
  transaction_id uuid primary key references ledger.transaction(id),
  queued_at timestamptz not null default clock_timestamp(),
  received_at timestamptz
);

create index aureus_delivery_pending_idx
  on ledger.aureus_delivery (queued_at, transaction_id) where received_at is null;

revoke all on ledger.aureus_delivery from public, anon, authenticated, service_role;

create function ledger.queue_aureus_delivery()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  insert into ledger.aureus_delivery (transaction_id) values (new.id);
  return new;
end;
$$;

revoke all on function ledger.queue_aureus_delivery() from public, anon, authenticated, service_role;

create trigger queue_aureus_delivery
after insert on ledger.transaction
for each row execute function ledger.queue_aureus_delivery();

-- A dedicated Vault secret grants access to this feed only. The VPS uses
-- the project's public key and never needs the Supabase service-role key.
create function public.rpc_aureus_ledger_feed(
  p_proof text, p_limit integer default 50, p_received uuid[] default '{}'::uuid[]
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_secret text;
  v_result jsonb;
begin
  if p_proof is null or length(p_proof) <> 64 or p_proof !~ '^[0-9a-f]{64}$'
     or p_limit is null or p_limit not between 0 and 100
     or p_received is null or cardinality(p_received) > 100 then
    raise exception 'Invalid Finance feed request.' using errcode = '22023';
  end if;

  select decrypted_secret into v_secret
    from vault.decrypted_secrets where name = 'aureus_ledger_feed_key_sha256';
  if v_secret is null or v_secret !~ '^[0-9a-f]{64}$' then
    raise exception 'Finance feed authentication failed.' using errcode = '42501';
  end if;
  if not authz.payment_proof_equal(extensions.digest(p_proof, 'sha256'), decode(v_secret, 'hex')) then
    raise exception 'Finance feed authentication failed.' using errcode = '42501';
  end if;

  update ledger.aureus_delivery set received_at = clock_timestamp()
   where transaction_id = any(p_received) and received_at is null;

  select coalesce(jsonb_agg(parcel.body order by parcel.queued_at, parcel.id), '[]'::jsonb)
    into v_result
  from (
    select t.id, d.queued_at, jsonb_build_object(
      'version', 1, 'id', t.id, 'kind', t.kind, 'currency', t.currency,
      'effective_at', t.effective_at, 'recorded_at', t.recorded_at,
      'order_id', t.order_id, 'order_reference', o.reference, 'reversal_of', t.reversal_of,
      'requires_posted_id', (
        select prior.id from ledger.transaction prior
        where prior.idempotency_key = case
          when t.kind = 'stay_cancelled_refund_due' then 'stay_paid:' || (t.related->>'payment_id')
          when t.kind = 'stay_refunded' then 'stay_paid:' || (t.related->>'payment_id')
          when t.kind = 'client_invoice_paid' then 'fin_invoice:' || (t.related->>'fin_invoice_id')
        end
      ),
      'test', coalesce(t.related->>'is_test' = 'true', false) or (
        exists (select 1 from public.payment p where p.order_id = t.order_id and p.is_test and p.paid_at is not null)
        and not exists (select 1 from public.payment p where p.order_id = t.order_id and not p.is_test and p.paid_at is not null)
      ),
      'provider_reference', coalesce(
        t.related->>'refund_reference', t.related->>'provider_ref', t.related->>'provider_reference',
        t.related->>'transfer_reference', t.related->>'payout_reference', t.related->>'paystack_reference',
        t.related->>'reference', t.related->>'number'
      ),
      'entries', (
        select coalesce(jsonb_agg(jsonb_build_object(
          'id', e.id::text, 'account', a.code, 'base', a.base, 'name', template.name,
          'kind', a.kind, 'normal_side', a.normal_side, 'currency', a.currency,
          'party_type', coalesce(e.party_type, a.party_type), 'party_id', coalesce(e.party_id, a.party_id),
          'debit_minor', e.debit::text, 'credit_minor', e.credit::text
        ) order by e.id), '[]'::jsonb)
        from ledger.entry e
        join ledger.account a on a.code = e.account_code
        join ledger.account template on template.code = a.base
        where e.transaction_id = t.id
      )
    ) as body
    from (select transaction_id, queued_at
          from ledger.aureus_delivery where received_at is null
          order by queued_at, transaction_id limit p_limit) d
    join ledger.transaction t on t.id = d.transaction_id
    left join public.order o on o.id = t.order_id
  ) parcel;

  return v_result;
end;
$$;

revoke all on function public.rpc_aureus_ledger_feed(text, integer, uuid[]) from public, anon, authenticated, service_role;
grant execute on function public.rpc_aureus_ledger_feed(text, integer, uuid[]) to anon;
notify pgrst, 'reload schema';
