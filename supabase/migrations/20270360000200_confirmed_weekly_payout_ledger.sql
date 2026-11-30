-- A Finance reconciliation can confirm cash already sent outside NexG. Its closed,
-- matched statement row is the evidence for one payout. Nothing here calls a provider.
create unique index weekly_payout_cash_reference
  on ledger.transaction ((related->>'cash_account'), (related->>'transfer_reference'))
  where kind = 'weekly_payout_confirmed';

create index if not exists fin_settled_entry_line_idx on public.fin_settled_entry (line_id);

create function ledger.post_confirmed_weekly_payout(p_line_id uuid, p_import_id uuid default null)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  l public.fin_settlement_line;
  r public.fin_settlement_run;
  evidence record;
  v_ref text;
  v_cash text;
  v_tx uuid;
  v_claim_count integer;
  v_source_count integer;
  v_sum bigint;
  v_bases integer;
  v_legs jsonb;
  v_allocations jsonb;
  v_prerequisites jsonb;
begin
  select * into strict l from public.fin_settlement_line where id = p_line_id for update;
  select id into v_tx from ledger.transaction
   where idempotency_key = 'weekly_payout:' || l.id::text;
  if found then return v_tx; end if;
  select * into strict r from public.fin_settlement_run where id = l.run_id;
  if r.state not in ('sending','sent','reconciled','closed')
     or l.state not in ('ready','approved','queued','sent','paid','cash_netted')
     or l.net_cents <= 0 or l.rail not in ('bank_eft','mpesa_b2c','mpesa_b2b') then
    return null;
  end if;
  v_cash := case when l.rail = 'bank_eft' then 'cash.bank' else 'cash.mpesa_b2c_wallet' end;
  v_ref := nullif(regexp_replace(upper(l.provider_ref), '[[:space:]]', '', 'g'), '');

  -- A person may explicitly link a bank receipt to a line which has no reference
  -- yet. Automatic receipt matches must agree with a reference already on the line.
  select s.id, s.receipt, s.completed_at, i.id as import_id, i.closed_by into evidence
    from public.fin_statement_match m
    join public.fin_statement_line s on s.id = m.line_id and s.import_id = m.import_id
    join public.fin_statement_import i on i.id = s.import_id
   where m.record_type = 'settlement_line' and m.record_id = l.id and m.result = 'matched'
     and i.status = 'closed' and i.closed_at is not null and i.closed_by is not null
     and (p_import_id is null or i.id = p_import_id)
     and i.source = case when l.rail = 'bank_eft' then 'bank' else 'mpesa_b2c' end
     and s.kind = 'payout' and s.direction = 'out' and s.amount_cents = l.net_cents
     and s.completed_at <= i.closed_at and nullif(btrim(s.receipt),'') is not null
     and (s.status_text is null or s.status_text ~* '^complete(d)?$')
     and s.receipt = regexp_replace(upper(s.receipt), '[[:space:]]', '', 'g')
     and (s.receipt = v_ref or (v_ref is null and m.rule = 'manual'))
     and (m.rule = 'receipt' or (m.rule = 'manual' and m.decided_by is not null and m.decided_at is not null))
     and not exists (select 1 from public.fin_statement_line x
           join public.fin_statement_import xi on xi.id = x.import_id
          where xi.source = i.source and xi.status <> 'void'
            and x.kind = 'reversal' and x.linked_receipt = s.receipt)
   order by i.closed_at, s.id limit 1;
  if not found then return null; end if;

  -- Provider-owned refund and Paystack payout rails settle elsewhere. A manual
  -- statement match cannot turn one of their transfers into a weekly payout.
  if exists (select 1 from public.mpesa_payout p where upper(p.receipt) = evidence.receipt)
     or exists (select 1 from public.paystack_transfer p
                 where upper(p.reference) = evidence.receipt or upper(p.transfer_code) = evidence.receipt) then
    raise exception 'This receipt belongs to a provider-managed payout.' using errcode = '23514';
  end if;

  select count(*) into v_claim_count from public.fin_settled_entry where line_id = l.id;
  with sources as (
    select e.id, e.transaction_id, t.order_id, a.base, (e.credit - e.debit)::bigint as amount
    from public.fin_settled_entry c
    join ledger.entry e on e.id = c.entry_id
    join ledger.transaction t on t.id = e.transaction_id
    join ledger.account a on a.code = e.account_code
    where c.line_id = l.id and c.run_id = l.run_id
      and a.party_id = l.party_id and a.party_type = l.party_type
      and (a.base like 'payable.%' or a.base = 'stay.host_share')
      and t.currency = 'KES' and a.currency = 'KES'
      and coalesce(t.related->>'is_test','false') <> 'true'
      and not (exists (select 1 from public.payment p where p.order_id = t.order_id
                      and p.is_test and p.paid_at is not null)
            and not exists (select 1 from public.payment p where p.order_id = t.order_id
                          and not p.is_test and p.paid_at is not null))
      and not exists (select 1 from public.rider_payout_entry p where p.entry_id = e.id and not p.is_test)
  ), by_base as (
    select base, sum(amount)::bigint as amount from sources group by base
  )
  select (select count(*) from sources), (select sum(amount) from sources),
         (select count(*) from by_base),
         (select jsonb_agg(jsonb_build_object('account', base, 'party_type', l.party_type, 'party_id', l.party_id,
             'debit', greatest(amount,0), 'credit', greatest(-amount,0)) order by base)
            from by_base where amount <> 0),
         (select jsonb_agg(jsonb_build_object('source_entry_id', id::text, 'source_transaction_id', transaction_id,
             'source_order_id', order_id, 'amount_minor', amount) order by id) from sources)
    into v_source_count, v_sum, v_bases, v_legs, v_allocations;
  if v_source_count = 0 or v_source_count <> v_claim_count then
    raise exception 'The weekly payout needs its complete set of live payable entries.' using errcode = '23514';
  end if;
  select jsonb_agg(distinct a->>'source_transaction_id' order by a->>'source_transaction_id')
    into v_prerequisites from jsonb_array_elements(v_allocations) as a;
  if v_sum <> l.net_cents then
    -- A rider can keep cash they already hold and receive only the remainder.
    -- There is one rider payable account, but the run never apportions retained
    -- cash across orders. Record only the confirmed external transfer.
    if l.party_type <> 'rider' or v_bases <> 1 or v_legs->0->>'account' <> 'payable.rider'
       or v_sum <> l.gross_cents or l.adjustment_cents <> 0 or v_sum <= l.net_cents then
      raise exception 'The claimed payable entries do not reconcile to the confirmed weekly transfer.' using errcode = '23514';
    end if;
    v_legs := jsonb_set(v_legs, '{0,debit}', to_jsonb(l.net_cents));
    v_allocations := case when v_source_count = 1
      then jsonb_set(v_allocations, '{0,amount_minor}', to_jsonb(l.net_cents)) else '[]'::jsonb end;
  end if;
  v_tx := ledger.post(
    p_kind => 'weekly_payout_confirmed', p_idempotency_key => 'weekly_payout:' || l.id::text,
    p_entries => v_legs || jsonb_build_array(jsonb_build_object('account',v_cash,'credit',l.net_cents)),
    p_effective_at => evidence.completed_at, p_city_id => r.city_id,
    p_actor_kind => 'staff', p_actor_id => evidence.closed_by, p_actor_label => 'Finance statement reconciliation',
    p_related => jsonb_build_object('settlement_line_id',l.id,'settlement_run_id',l.run_id,
      'transfer_reference',evidence.receipt,'cash_account',v_cash,'rail',l.rail,
      'statement_import_id',evidence.import_id,'statement_line_id',evidence.id,
      'amount_minor',l.net_cents,'allocations',v_allocations,'requires_posted_ids',v_prerequisites));

  -- The run builder reads ALL unclaimed payable entries, including debits.
  -- Claim our clearing entries so the next run cannot deduct this payout again.
  insert into public.fin_settled_entry (entry_id,line_id,run_id)
    select e.id,l.id,l.run_id from ledger.entry e join ledger.account a on a.code = e.account_code
     where e.transaction_id = v_tx and a.party_id = l.party_id and a.party_type = l.party_type;

  if l.state <> 'paid' or l.paid_at is null or v_ref is null then
    update public.fin_settlement_line set state = 'paid', paid_at = coalesce(paid_at,evidence.completed_at),
      provider_ref = coalesce(nullif(btrim(provider_ref),''),evidence.receipt) where id = l.id;
  end if;
  return v_tx;
end;
$$;
revoke all on function ledger.post_confirmed_weekly_payout(uuid,uuid) from public, anon, authenticated, service_role;

create function ledger.weekly_payout_on_statement_close() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  line_id uuid;
begin
  for line_id in select distinct m.record_id from public.fin_statement_match m
      where m.import_id = new.id and m.record_type = 'settlement_line' and m.result = 'matched'
      order by m.record_id
  loop
    perform ledger.post_confirmed_weekly_payout(line_id,new.id);
  end loop;
  return new;
end;
$$;
revoke all on function ledger.weekly_payout_on_statement_close() from public, anon, authenticated, service_role;
create trigger weekly_payout_on_statement_close after update of status on public.fin_statement_import
  for each row when (new.status = 'closed' and old.status is distinct from new.status)
  execute function ledger.weekly_payout_on_statement_close();

create function ledger.weekly_payout_on_paid() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform ledger.post_confirmed_weekly_payout(new.id);
  return new;
end;
$$;
revoke all on function ledger.weekly_payout_on_paid() from public, anon, authenticated, service_role;
create trigger weekly_payout_on_paid after update of state, provider_ref, paid_at on public.fin_settlement_line
  for each row when (new.state = 'paid' and
    (old.state is distinct from new.state or old.provider_ref is distinct from new.provider_ref
     or old.paid_at is distinct from new.paid_at))
  execute function ledger.weekly_payout_on_paid();
