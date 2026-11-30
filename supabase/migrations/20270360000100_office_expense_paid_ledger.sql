-- Office Finance records a budget expense before it knows how or when it
-- was paid. The existing Pay action is the cash-basis journal boundary.
alter table public.fin_office_expense
  add column paid_txn_id uuid unique references ledger.transaction (id) on delete restrict,
  add constraint fin_office_expense_posted_is_paid check (paid_txn_id is null or status = 'paid');

comment on table public.fin_office_expense is
  'Office spending recorded by staff. Marking a recorded expense paid posts a balanced KES journal. Payments recorded before posting was enabled retain their original history.';
comment on column public.fin_office_expense.paid_txn_id is
  'Journal created in the same transaction as the Admin Pay action. Null on previously paid expenses.';

insert into ledger.account (code, base, name, kind, party_type, normal_side)
select 'expense.office.' || category, 'expense.office.' || category, label, 'expense', 'nexg', 'D'
from (values
  ('rent_utilities', 'Office rent and utilities'),
  ('salaries_wages', 'Office salaries and wages'),
  ('office_supplies', 'Office supplies'),
  ('transport_travel', 'Office transport and travel'),
  ('it_systems', 'Office IT and systems'),
  ('marketing', 'Office marketing'),
  ('professional_fees', 'Office professional fees'),
  ('repairs_maintenance', 'Office repairs and maintenance'),
  ('insurance', 'Office insurance'),
  ('bank_charges', 'Office bank charges'),
  ('staff_welfare', 'Office staff welfare'),
  ('other', 'Other office expenses')
) as categories(category, label);

-- The form identifies a payment instrument. Its M-PESA option does not
-- identify a paybill, till or B2C wallet and Card does not identify a
-- company bank account or credit card. Retain that distinction until
-- the funding account is identified during reconciliation.
insert into ledger.account (code, base, name, kind, party_type, normal_side) values
  ('cash.office_on_hand', 'cash.office_on_hand', 'Office cash on hand', 'asset', 'nexg', 'D'),
  ('clearing.office_mpesa', 'clearing.office_mpesa', 'Office M-PESA payment clearing', 'clearing', 'nexg', 'C'),
  ('clearing.office_card', 'clearing.office_card', 'Office card payment clearing', 'clearing', 'nexg', 'C'),
  ('clearing.office_other', 'clearing.office_other', 'Other office payment clearing', 'clearing', 'nexg', 'C');

create function ledger.tg_office_expense_paid()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_funding_account text;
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

  new.paid_txn_id := ledger.post(
    p_kind => 'office_expense_paid',
    p_idempotency_key => 'office_expense_paid:' || new.id::text,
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
create trigger office_expense_paid_ledger
  before insert or update or delete on public.fin_office_expense
  for each row execute function ledger.tg_office_expense_paid();

-- Preserve the other source branches, grants and callers of the statement
-- matcher. Historical office payments still correctly show no expected journal.
do $$
declare
  v_original text := pg_get_functiondef('public.fn_fin_statement_records(text,timestamptz,timestamptz,text[])'::regprocedure);
  v_updated text;
begin
  v_updated := regexp_replace(v_original,
    'false,[[:space:]]+null,[[:space:]]+src.bank and e.payment_method',
    'e.paid_txn_id is not null, case when e.paid_txn_id is not null then true end,
         src.bank and e.payment_method');
  if v_original = v_updated then
    raise exception 'Office expense statement matching no longer has the expected shape.';
  end if;
  execute replace(v_updated, ' (not posted to the ledger by design)', '');
end;
$$;
