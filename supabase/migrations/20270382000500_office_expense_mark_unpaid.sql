-- Office Finance can mark a paid office expense as not paid again, for an
-- expense marked paid by mistake. The payment journal is reversed, not
-- deleted, so the ledger keeps both entries and the reason.
--
-- Rollback:
--   drop function public.rpc_office_expense_unpay(uuid, text);
--   delete from audit.action_registry where action = 'finance.office_expense_unpaid';
--   re-run ledger.tg_office_expense_paid() from 20270360000100. An expense
--   paid again after being marked not paid keeps its journal, whose key ends
--   in a random suffix; the old function never reads that key.

-- 1. The trigger accepts the one way back: rpc_office_expense_unpay clears the
--    journal of an expense whose journal it has just reversed. A second Pay
--    posts a new journal under a new key, because ledger.post answers a known
--    key with the old (reversed) journal.
create or replace function ledger.tg_office_expense_paid()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_funding_account text;
  v_key text;
begin
  if tg_op = 'DELETE' then
    if old.paid_txn_id is not null then
      raise exception 'A journalled office expense must be retained.' using errcode = '23514';
    end if;
    return old;
  end if;
  if tg_op = 'INSERT' then
    if new.paid_txn_id is not null then
      raise exception 'An office payment journal is assigned by the Pay action.' using errcode = '23514';
    end if;
    return new;
  end if;
  if new.paid_txn_id is distinct from old.paid_txn_id then
    if old.paid_txn_id is not null and new.paid_txn_id is null and new.status = 'approved'
       and coalesce(current_setting('nexg.office_expense_unpay', true), '') = new.id::text
       and exists (select 1 from ledger.transaction t where t.reversal_of = old.paid_txn_id) then
      return new;
    end if;
    raise exception 'An office payment journal cannot be reassigned.' using errcode = '23514';
  end if;
  if old.paid_txn_id is not null and
    (new.number, new.spent_on, new.amount_cents, new.category, new.status,
     new.payment_method, new.payment_reference, new.paid_on) is distinct from
    (old.number, old.spent_on, old.amount_cents, old.category, old.status,
     old.payment_method, old.payment_reference, old.paid_on) then
    raise exception 'Correct a posted office payment with a ledger reversal.' using errcode = '23514';
  end if;
  if old.status <> 'approved' or new.status <> 'paid' then
    return new;
  end if;

  case new.payment_method
    when 'bank_transfer', 'cheque' then v_funding_account := 'cash.bank';
    when 'cash' then v_funding_account := 'cash.office_on_hand';
    when 'mpesa' then v_funding_account := 'clearing.office_mpesa';
    when 'card' then v_funding_account := 'clearing.office_card';
    when 'other' then v_funding_account := 'clearing.office_other';
    else raise exception 'Choose how the office expense was paid.' using errcode = '22023';
  end case;

  v_key := 'office_expense_paid:' || new.id::text;
  if exists (select 1 from ledger.transaction t where t.idempotency_key = v_key) then
    v_key := v_key || ':' || gen_random_uuid()::text;
  end if;

  new.paid_txn_id := ledger.post(
    p_kind => 'office_expense_paid',
    p_idempotency_key => v_key,
    p_entries => jsonb_build_array(
      jsonb_build_object('account', 'expense.office.' || new.category, 'debit', new.amount_cents),
      jsonb_build_object('account', v_funding_account, 'credit', new.amount_cents)),
    p_effective_at => (new.paid_on + time '12:00') at time zone 'Africa/Nairobi',
    p_actor_kind => 'staff', p_actor_id => new.paid_by,
    p_reason_code => 'office_expense_paid',
    p_related => jsonb_strip_nulls(jsonb_build_object(
      'office_expense_id', new.id, 'number', new.number, 'reference', new.payment_reference,
      'category', new.category, 'payment_method', new.payment_method)));
  return new;
end;
$$;

revoke all on function ledger.tg_office_expense_paid() from public, anon, authenticated, service_role;

insert into audit.action_registry
  (action, module, default_severity, needs_review, two_person, money, pii_fields, description)
values
  ('finance.office_expense_unpaid', 'finance', 'notice', false, false, true, '{}',
   'A paid office expense was marked not paid, with a reason; its payment journal was reversed')
on conflict (action) do nothing;

-- 2. Mark not paid. Same people as Pay (authz.office_expense_require), a
--    reason is required, and the audit trail keeps how it had been paid.
create function public.rpc_office_expense_unpay(p_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_staff uuid := authz.office_expense_require();
  v_old public.fin_office_expense;
  v_new public.fin_office_expense;
  v_reversal uuid;
begin
  if nullif(btrim(p_reason), '') is null then
    raise exception 'Say why it is not paid.' using errcode = '22023';
  end if;
  if length(btrim(p_reason)) > 500 then
    raise exception 'Keep the reason under 500 characters.' using errcode = '22023';
  end if;
  select * into v_old from public.fin_office_expense where id = p_id for update;
  if v_old.id is null then
    raise exception 'That expense no longer exists.' using errcode = 'P0002';
  end if;
  if v_old.status <> 'paid' then
    raise exception 'Only a paid expense can be marked not paid.' using errcode = '23514';
  end if;

  if v_old.paid_txn_id is not null then
    v_reversal := ledger.reverse(
      p_transaction_id => v_old.paid_txn_id,
      p_reason_code => 'office_expense_unpaid',
      p_reason_text => btrim(p_reason),
      p_actor_kind => 'staff',
      p_actor_id => v_staff);
  end if;

  perform set_config('nexg.office_expense_unpay', p_id::text, true);
  update public.fin_office_expense
  set status = 'approved',
      payment_method = null,
      payment_reference = null,
      paid_on = null,
      paid_by = null,
      paid_txn_id = null,
      updated_at = now()
  where id = p_id
  returning * into v_new;
  perform set_config('nexg.office_expense_unpay', '', true);

  perform audit.log(
    p_actor_type => 'staff', p_module => 'finance', p_action => 'finance.office_expense_unpaid',
    p_actor_id => v_staff,
    p_target_type => 'fin_office_expense', p_target_id => p_id,
    p_target_label => v_new.number || ' · ' || v_new.description,
    p_before => jsonb_strip_nulls(jsonb_build_object(
      'status', v_old.status, 'payment_method', v_old.payment_method,
      'payment_reference', v_old.payment_reference, 'paid_on', v_old.paid_on,
      'paid_txn_id', v_old.paid_txn_id)),
    p_after => jsonb_strip_nulls(jsonb_build_object(
      'status', v_new.status, 'reason', btrim(p_reason), 'reversal_txn_id', v_reversal)));
end;
$$;

revoke execute on function public.rpc_office_expense_unpay(uuid, text) from public, anon;
grant execute on function public.rpc_office_expense_unpay(uuid, text) to authenticated, service_role;
