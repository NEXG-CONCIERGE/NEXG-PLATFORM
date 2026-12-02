/**
 * The company expense report: what NexG spent in one day or one month,
 * from Office Finance's expenses. Pure functions over rows already read;
 * the route reads them in one query and hands the result to the PDF or
 * the CSV.
 */

import { EXPENSE_CATEGORIES, PAYMENT_METHODS, SPEND } from './office-finance';

export interface ExpensePeriod {
  kind: 'day' | 'month';
  /** YYYY-MM-DD for a day, YYYY-MM for a month. */
  key: string;
  from: string;
  to: string;
}

/** The period asked for, or null when it is not a real day or month. */
export function expensePeriod(kind: string | null, value: string | null): ExpensePeriod | null {
  if (!value) return null;
  if (kind === 'day' && /^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$/.test(value)) {
    const d = new Date(`${value}T00:00:00Z`);
    if (d.toISOString().slice(0, 10) !== value) return null;
    return { kind: 'day', key: value, from: value, to: value };
  }
  if (kind === 'month' && /^\d{4}-(0[1-9]|1[0-2])$/.test(value)) {
    const [y, m] = value.split('-').map(Number) as [number, number];
    const last = new Date(Date.UTC(y, m, 0)).getUTCDate();
    return {
      kind: 'month',
      key: value,
      from: `${value}-01`,
      to: `${value}-${String(last).padStart(2, '0')}`,
    };
  }
  return null;
}

export interface ExpenseReportRow {
  number: string;
  spent_on: string;
  description: string;
  category: string;
  payee: string;
  amount_cents: number;
  status: string;
  payment_method: string | null;
  payment_reference: string | null;
  paid_on: string | null;
}

export interface ExpenseSummary {
  spentCents: number;
  paidCents: number;
  unpaidCents: number;
  categories: { key: string; label: string; cents: number }[];
  /** Spend only (recorded and paid), oldest first. */
  items: ExpenseReportRow[];
}

export function categoryLabel(key: string): string {
  return EXPENSE_CATEGORIES[key]?.label ?? key;
}

/** "Paid · M-PESA" or "Not paid". */
export function statusText(row: Pick<ExpenseReportRow, 'status' | 'payment_method'>): string {
  if (row.status === 'paid') {
    const how = row.payment_method ? PAYMENT_METHODS[row.payment_method] : null;
    return how ? `Paid · ${how}` : 'Paid';
  }
  return 'Not paid';
}

/** Totals, spend by category (largest first) and the list; turned down and cancelled are left out. */
export function summarise(rows: ExpenseReportRow[]): ExpenseSummary {
  const items = rows
    .filter((r) => SPEND.has(r.status))
    .sort((a, b) => a.spent_on.localeCompare(b.spent_on) || a.number.localeCompare(b.number));
  const totals = new Map<string, number>();
  let spent = 0;
  let paid = 0;
  for (const r of items) {
    const cents = Number(r.amount_cents);
    spent += cents;
    if (r.status === 'paid') paid += cents;
    totals.set(r.category, (totals.get(r.category) ?? 0) + cents);
  }
  return {
    spentCents: spent,
    paidCents: paid,
    unpaidCents: spent - paid,
    categories: [...totals.entries()]
      .sort((a, b) => b[1] - a[1])
      .map(([key, cents]) => ({ key, label: categoryLabel(key), cents })),
    items,
  };
}

/* A cell a spreadsheet would run as a formula starts with a quote instead. */
const safe = (text: string) => (/^[=+\-@\t\r]/.test(text) ? `'${text}` : text);
const shillings = (cents: number) => (cents / 100).toFixed(2);

/** The report as spreadsheet rows: every expense, then the totals by category. */
export function expenseCsvRows(s: ExpenseSummary): (string | number)[][] {
  return [
    [
      'Date',
      'Number',
      'Description',
      'Category',
      'Paid to',
      'Status',
      'Payment method',
      'Payment reference',
      'Paid on',
      'Amount (KES)',
    ],
    ...s.items.map((r) => [
      r.spent_on,
      r.number,
      safe(r.description),
      categoryLabel(r.category),
      safe(r.payee),
      r.status === 'paid' ? 'Paid' : 'Not paid',
      r.payment_method ? (PAYMENT_METHODS[r.payment_method] ?? r.payment_method) : '',
      safe(r.payment_reference ?? ''),
      r.paid_on ?? '',
      shillings(Number(r.amount_cents)),
    ]),
    [],
    ['Category', 'Amount (KES)'],
    ...s.categories.map((c) => [c.label, shillings(c.cents)]),
    ['Total spent', shillings(s.spentCents)],
    ['Paid', shillings(s.paidCents)],
    ['Still to pay', shillings(s.unpaidCents)],
  ];
}
