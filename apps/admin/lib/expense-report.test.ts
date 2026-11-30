import { describe, expect, it } from 'vitest';

import {
  expenseCsvRows,
  expensePeriod,
  statusText,
  summarise,
  type ExpenseReportRow,
} from './expense-report';

const row = (over: Partial<ExpenseReportRow>): ExpenseReportRow => ({
  number: 'EXP-2026-0001',
  spent_on: '2026-11-03',
  description: 'Printer paper',
  category: 'office_supplies',
  payee: 'Sample Stationers',
  amount_cents: 250_000,
  status: 'approved',
  payment_method: null,
  payment_reference: null,
  paid_on: null,
  ...over,
});

describe('expensePeriod', () => {
  it('reads a day and a month', () => {
    expect(expensePeriod('day', '2026-11-30')).toEqual({
      kind: 'day',
      key: '2026-11-30',
      from: '2026-11-30',
      to: '2026-11-30',
    });
    expect(expensePeriod('month', '2026-02')).toMatchObject({
      from: '2026-02-01',
      to: '2026-02-28',
    });
    expect(expensePeriod('month', '2028-02')?.to).toBe('2028-02-29');
  });

  it('turns away anything else', () => {
    expect(expensePeriod('day', '2026-02-30')).toBeNull();
    expect(expensePeriod('day', '2026-11')).toBeNull();
    expect(expensePeriod('month', '2026-13')).toBeNull();
    expect(expensePeriod('week', '2026-11-30')).toBeNull();
    expect(expensePeriod('month', null)).toBeNull();
  });
});

describe('summarise', () => {
  const rows = [
    row({ number: 'EXP-2026-0003', spent_on: '2026-11-05', amount_cents: 100_000 }),
    row({
      number: 'EXP-2026-0002',
      category: 'transport_travel',
      amount_cents: 400_000,
      status: 'paid',
      payment_method: 'mpesa',
    }),
    row({ number: 'EXP-2026-0004', amount_cents: 999_999, status: 'cancelled' }),
    row({ number: 'EXP-2026-0001', status: 'submitted' }),
  ];

  it('totals spend, paid and unpaid, leaving out cancelled', () => {
    const s = summarise(rows);
    expect(s.spentCents).toBe(750_000);
    expect(s.paidCents).toBe(400_000);
    expect(s.unpaidCents).toBe(350_000);
    expect(s.items.map((r) => r.number)).toEqual([
      'EXP-2026-0001',
      'EXP-2026-0002',
      'EXP-2026-0003',
    ]);
    expect(s.categories).toEqual([
      { key: 'transport_travel', label: 'Transport & Travel', cents: 400_000 },
      { key: 'office_supplies', label: 'Office Supplies', cents: 350_000 },
    ]);
  });

  it('writes the status and a safe CSV', () => {
    expect(statusText({ status: 'paid', payment_method: 'mpesa' })).toBe('Paid · M-PESA');
    expect(statusText({ status: 'approved', payment_method: null })).toBe('Recorded');
    const csv = expenseCsvRows(summarise([row({ description: '=HYPERLINK("x")' })]));
    expect(csv[1]![2]).toBe('\'=HYPERLINK("x")');
    expect(csv[1]![9]).toBe('2500.00');
    expect(csv.at(-3)).toEqual(['Total spent', '2500.00']);
  });
});
