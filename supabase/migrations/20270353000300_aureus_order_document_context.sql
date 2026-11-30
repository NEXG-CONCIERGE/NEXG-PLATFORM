-- Capture document context with the same committed source posting as the ledger.
alter table ledger.aureus_delivery add column document_context jsonb;

create function ledger.aureus_order_document_context(p_order_id uuid, p_kind text, p_recorded_at timestamptz)
returns jsonb
language sql stable
set search_path = ''
as $$
  select jsonb_build_object(
    'order', jsonb_build_object(
      'id', o.id, 'reference', o.reference, 'payment_method', o.payment_method,
      'guest_id', o.guest_id, 'guest_name', nullif(trim(g.name), ''),
      'merchant_id', o.merchant_id, 'merchant_name', m.trading_name,
      'rider_id', o.rider_id, 'rider_name', nullif(trim(concat_ws(' ', r.first_name, r.last_name)), ''),
      'qr_scan_id', o.qr_scan_id, 'property_qr_id', o.property_qr_id, 'unit_id', u.id, 'unit_name', u.name,
      'host_id', h.id, 'host_name', nullif(trim(h.display_name), ''),
      'subtotal_minor', o.subtotal_cents::text, 'delivery_minor', o.delivery_fee_cents::text,
      'service_minor', o.service_fee_cents::text, 'total_minor', o.total_cents::text,
      'items', coalesce((select jsonb_agg(jsonb_build_object('name', i.name, 'quantity', i.quantity,
           'subtotal_minor', i.line_total_cents::text) order by i.created_at, i.id)
        from public.order_item i where i.order_id = o.id and i.removed_at is null), '[]'::jsonb)
    ),
    'receipt', case
      when p_kind is distinct from 'order_sale_recognised' then null
      when p.id is not null then jsonb_build_object(
        'id', p.id, 'reference', p.provider_ref, 'confirmed_at', p.paid_at,
        'channel', coalesce(p.channel, o.payment_method::text), 'amount_minor', p.amount_cents::text
      )
      when o.payment_method = 'cash_on_delivery' and o.payment_status = 'collected' then jsonb_build_object(
        'id', null, 'reference', o.reference || '/cash', 'confirmed_at', p_recorded_at,
        'channel', 'cash', 'amount_minor', o.total_cents::text
      )
    end
  )
  from public."order" o
  join public.merchant m on m.id = o.merchant_id
  left join public.guest g on g.id = o.guest_id
  left join public.rider r on r.id = o.rider_id
  left join public.unit u on u.id = case
    when o.delivery_context->>'owner_type' = 'unit'
      and o.delivery_context->>'owner_id' ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
    then (o.delivery_context->>'owner_id')::uuid end
  left join public.host h on h.id = u.host_id
  left join lateral (
    select x.id, x.provider_ref, x.paid_at, x.channel, x.amount_cents
    from public.payment x
    where x.order_id = o.id and x.intent = 'order' and x.state = 'paid'
      and not x.is_test and x.provider_ref is not null and x.paid_at is not null
      and x.amount_cents = o.total_cents and x.currency = o.currency
      and o.payment_method not in ('on_account', 'charge_to_room', 'cash_on_delivery')
    order by x.paid_at desc, x.id
    limit 1
  ) p on true
  where o.id = p_order_id;
$$;
revoke all on function ledger.aureus_order_document_context(uuid, text, timestamptz) from public, anon, authenticated, service_role;

create or replace function ledger.queue_aureus_delivery()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_context jsonb;
begin
  if new.order_id is not null then
    if new.kind <> 'order_sale_recognised' then
      select jsonb_build_object('order', d.document_context->'order')
        into v_context
        from ledger.transaction t join ledger.aureus_delivery d on d.transaction_id = t.id
       where t.idempotency_key = 'sale:' || new.order_id::text
         and d.document_context is not null;
    end if;
    if v_context is null then
      begin
        v_context := ledger.aureus_order_document_context(new.order_id, new.kind, new.recorded_at);
      exception when others then
        -- Preserve checkout even if the accounting projection needs repair.
        v_context := jsonb_build_object('document_context_error', SQLSTATE);
      end;
    end if;
  end if;
  insert into ledger.aureus_delivery (transaction_id, document_context) values (new.id, v_context);
  return new;
end;
$$;

create function ledger.aureus_payout_allocations(p_transaction_id uuid)
returns jsonb
language sql stable
set search_path = ''
as $$
  select case
    when jsonb_typeof(t.related->'allocations') = 'array' then t.related->'allocations'
    when t.kind = 'merchant_paid_by_paystack' then (
      select coalesce(jsonb_agg(jsonb_build_object('source_entry_id', accrued.id::text, 'amount_minor', released.debit::text)), '[]'::jsonb)
      from ledger.entry released
      join ledger.account paid_account on paid_account.code = released.account_code
      join ledger.transaction sale on sale.idempotency_key = 'sale:' || t.order_id::text
      join ledger.entry accrued on accrued.transaction_id = sale.id and accrued.account_code = released.account_code
      where released.transaction_id = t.id and paid_account.base = 'payable.merchant'
        and accrued.credit >= released.debit and released.debit > 0
    )
    else '[]'::jsonb
  end
  from ledger.transaction t where t.id = p_transaction_id;
$$;
revoke all on function ledger.aureus_payout_allocations(uuid) from public, anon, authenticated, service_role;

create or replace function public.rpc_aureus_ledger_feed(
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
    ) || coalesce(d.document_context, '{}'::jsonb) || case
      when t.kind = 'weekly_payout_confirmed' then
        jsonb_build_object('requires_posted_ids', t.related->'requires_posted_ids')
      else '{}'::jsonb end || case
      when t.kind = 'merchant_paid_by_paystack' or jsonb_typeof(t.related->'allocations') = 'array' then
        jsonb_build_object('payout', jsonb_build_object('allocations', ledger.aureus_payout_allocations(t.id)))
      else '{}'::jsonb end as body
    from (select transaction_id, queued_at, document_context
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
