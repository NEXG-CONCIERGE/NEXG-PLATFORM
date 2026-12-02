/**
 * Office finance vocabulary and arithmetic: expense categories (with the
 * colours the charts use), statuses, payment methods, and the sums the
 * page shows. Pure functions over rows already read from the database.
 */

import type { Tone } from './portal';

export const EXPENSE_CATEGORIES: Record<string, { label: string; color: string }> = {
  rent_utilities: { label: 'Rent & Utilities', color: '#F5B800' },
  salaries_wages: { label: 'Salaries & Wages', color: '#141414' },
  office_supplies: { label: 'Office Supplies', color: '#FFD45C' },
  transport_travel: { label: 'Transport & Travel', color: '#8A8578' },
  it_systems: { label: 'IT & Systems', color: '#C9C4B8' },
  marketing: { label: 'Marketing', color: '#E8730C' },
  professional_fees: { label: 'Professional Fees', color: '#2F6FDB' },
  repairs_maintenance: { label: 'Repairs & Maintenance', color: '#1F9D55' },
  insurance: { label: 'Insurance', color: '#A855F7' },
  bank_charges: { label: 'Bank Charges', color: '#6F6A61' },
  staff_welfare: { label: 'Staff Welfare', color: '#D9467A' },
  other: { label: 'Other', color: '#E9E3D4' },
};

export const EXPENSE_STATUS: Record<string, { label: string; tone: Tone }> = {
  /* Recorded, not paid yet. The database calls it approved; submitted is left over from
     when a second person approved each one, and reads the same. */
  approved: { label: 'Not Paid', tone: 'amber' },
  submitted: { label: 'Not Paid', tone: 'amber' },
  paid: { label: 'Paid', tone: 'green' },
  rejected: { label: 'Turned Down', tone: 'red' },
  cancelled: { label: 'Cancelled', tone: 'grey' },
};

export const PAYMENT_METHODS: Record<string, string> = {
  mpesa: 'M-PESA',
  bank_transfer: 'Bank Transfer',
  cash: 'Cash',
  card: 'Card',
  cheque: 'Cheque',
  other: 'Other',
};

/** Recorded and paid expenses are spend; turned down and cancelled are not. */
export const SPEND = new Set(['approved', 'submitted', 'paid']);

/** The status a list filters by: a left-over submitted one is recorded. */
export function expenseStatus(status: string): string {
  return status === 'submitted' ? 'approved' : status;
}

export interface ExpenseLike {
  spent_on: string;
  category: string;
  amount_cents: number;
  status: string;
}

export interface BudgetLike {
  month: string;
  category: string;
  amount_cents: number;
}

/** First days of every month a period touches: 2026-11-03..2026-12-02 → [Nov 1, Dec 1]. */
export function monthsBetween(from: string, to: string): string[] {
  const out: string[] = [];
  let y = Number(from.slice(0, 4));
  let m = Number(from.slice(5, 7));
  const endKey = to.slice(0, 7);
  for (let i = 0; i < 240; i++) {
    const key = `${y}-${String(m).padStart(2, '0')}`;
    out.push(`${key}-01`);
    if (key >= endKey) break;
    m += 1;
    if (m > 12) {
      m = 1;
      y += 1;
    }
  }
  return out;
}

/** The n months ending with the month of `day`, oldest first. */
export function lastMonths(day: string, n: number): string[] {
  let y = Number(day.slice(0, 4));
  let m = Number(day.slice(5, 7));
  const out: string[] = [];
  for (let i = 0; i < n; i++) {
    out.unshift(`${y}-${String(m).padStart(2, '0')}-01`);
    m -= 1;
    if (m < 1) {
      m = 12;
      y -= 1;
    }
  }
  return out;
}

/** The period of the same length just before this one. */
export function previousPeriod(from: string, to: string): { from: string; to: string } {
  const day = 86_400_000;
  const a = Date.parse(`${from}T00:00:00Z`);
  const b = Date.parse(`${to}T00:00:00Z`);
  const length = Math.round((b - a) / day) + 1;
  const iso = (ms: number) => new Date(ms).toISOString().slice(0, 10);
  return { from: iso(a - length * day), to: iso(a - day) };
}

/**
 * What a KPI's change is measured against, for the "▲ +12.6% vs Oct" line:
 * the month's name when the earlier period lies inside one month, otherwise
 * "vs prior period".
 */
export function vsLabel(before: { from: string; to: string }): string {
  if (before.from.slice(0, 7) !== before.to.slice(0, 7)) return 'vs prior period';
  const month = new Date(`${before.from}T00:00:00Z`).toLocaleDateString('en-GB', {
    month: 'short',
    timeZone: 'UTC',
  });
  return `vs ${month}`;
}

/** Spend (recorded and paid) between two days, inclusive. */
export function spendBetween(rows: ExpenseLike[], from: string, to: string): number {
  return rows
    .filter((r) => SPEND.has(r.status) && r.spent_on >= from && r.spent_on <= to)
    .reduce((s, r) => s + r.amount_cents, 0);
}

/** Spend per category, largest first, with each one's share of the total. */
export function byCategory(
  rows: ExpenseLike[],
): { key: string; label: string; cents: number; share: number; color: string }[] {
  const totals = new Map<string, number>();
  for (const r of rows) {
    if (!SPEND.has(r.status)) continue;
    totals.set(r.category, (totals.get(r.category) ?? 0) + r.amount_cents);
  }
  const all = [...totals.values()].reduce((s, v) => s + v, 0);
  return [...totals.entries()]
    .sort((a, b) => b[1] - a[1])
    .map(([key, cents]) => ({
      key,
      label: EXPENSE_CATEGORIES[key]?.label ?? key,
      cents,
      share: all > 0 ? (cents / all) * 100 : 0,
      color: EXPENSE_CATEGORIES[key]?.color ?? '#C9C4B8',
    }));
}

/** Spend per calendar month for the given month starts. */
export function monthlySpend(
  rows: ExpenseLike[],
  months: string[],
): { month: string; cents: number }[] {
  return months.map((month) => {
    const key = month.slice(0, 7);
    const cents = rows
      .filter((r) => SPEND.has(r.status) && r.spent_on.slice(0, 7) === key)
      .reduce((s, r) => s + r.amount_cents, 0);
    return { month, cents };
  });
}

/** Total budget for the given months, optionally for one category. */
export function budgetFor(budgets: BudgetLike[], months: string[], category?: string): number {
  const want = new Set(months.map((m) => m.slice(0, 7)));
  return budgets
    .filter((b) => want.has(b.month.slice(0, 7)) && (!category || b.category === category))
    .reduce((s, b) => s + b.amount_cents, 0);
}

/** Spend as a share of budget; null when no budget is set. */
export function utilisation(spendCents: number, budgetCents: number): number | null {
  if (budgetCents <= 0) return null;
  return (spendCents / budgetCents) * 100;
}

/**
 * The expense date written out in words, shown under the date field. The
 * browser lays the field out month-first or day-first by its own settings,
 * so 03/11/2026 typed as 3 November can be saved as 11 March. Spelling it
 * out makes the month impossible to miss.
 */
export function spelledDay(iso: string): string | undefined {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(iso)) return undefined;
  return new Date(`${iso}T12:00:00+03:00`).toLocaleDateString('en-GB', {
    weekday: 'long',
    day: 'numeric',
    month: 'long',
    year: 'numeric',
    timeZone: 'Africa/Nairobi',
  });
}
