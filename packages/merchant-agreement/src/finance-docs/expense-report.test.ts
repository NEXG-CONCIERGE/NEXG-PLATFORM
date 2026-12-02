import { writeFileSync } from 'node:fs';
import { join } from 'node:path';

import { PDFDocument } from 'pdf-lib';
import { describe, expect, it } from 'vitest';

import { NEXG_DOCUMENT_COMPANY } from './company';
import { renderExpenseReport, type ExpenseReportItem } from './index';

/* Invented expenses, never real ones. Set DOCS_OUT to a folder to keep the PDFs. */
const out = process.env.DOCS_OUT;

const item = (i: number): ExpenseReportItem => ({
  spentOn: `2026-11-${String((i % 28) + 1).padStart(2, '0')}`,
  number: `EXP-2026-${String(i).padStart(4, '0')}`,
  description:
    i % 4 ? `Office item ${i}` : `A long description for item ${i} that will not fit its column`,
  category: i % 2 ? 'Office Supplies' : 'Transport & Travel',
  payee: `Sample Supplier ${i}`,
  status: i % 3 ? 'Paid · M-PESA' : 'Recorded',
  cents: 150000 + i * 100,
});

describe('expense report', () => {
  it('draws a month with every expense across pages', async () => {
    const items = Array.from({ length: 90 }, (_, i) => item(i + 1));
    const spent = items.reduce((s, x) => s + x.cents, 0);
    const r = await renderExpenseReport({
      reference: 'EXP-RPT-2026-11',
      kind: 'month',
      period: '2026-11',
      issueDate: '2026-11-30',
      generatedBy: 'Sample Staff',
      spentCents: spent,
      paidCents: spent - 300000,
      unpaidCents: 300000,
      categories: [
        { label: 'Office Supplies', cents: Math.round(spent * 0.6) },
        { label: 'Transport & Travel', cents: spent - Math.round(spent * 0.6) },
      ],
      items,
      company: NEXG_DOCUMENT_COMPANY,
    });
    const pdf = await PDFDocument.load(r.bytes);
    expect(pdf.getTitle()).toBe('Expense Report EXP-RPT-2026-11');
    expect(r.pages).toBeGreaterThan(2);
    if (out) writeFileSync(join(out, 'expense-month.pdf'), r.bytes);
  }, 30_000);

  it('draws an empty day on one page', async () => {
    const r = await renderExpenseReport({
      reference: 'EXP-RPT-2026-11-30',
      kind: 'day',
      period: '2026-11-30',
      issueDate: '2026-11-30',
      generatedBy: 'Sample Staff',
      spentCents: 0,
      paidCents: 0,
      unpaidCents: 0,
      categories: [],
      items: [],
      company: NEXG_DOCUMENT_COMPANY,
    });
    expect(r.pages).toBe(1);
    if (out) writeFileSync(join(out, 'expense-day-empty.pdf'), r.bytes);
  }, 30_000);

  it('draws a day with its expenses', async () => {
    const items = [1, 2, 3].map((i) => ({ ...item(i), spentOn: '2026-12-02' }));
    const spent = items.reduce((s, x) => s + x.cents, 0);
    const r = await renderExpenseReport({
      reference: 'EXP-RPT-2026-12-02',
      kind: 'day',
      period: '2026-12-02',
      issueDate: '2026-12-02',
      generatedBy: 'Sample Staff',
      spentCents: spent,
      paidCents: items[0]!.cents + items[1]!.cents,
      unpaidCents: items[2]!.cents,
      categories: [{ label: 'Office Supplies', cents: spent }],
      items,
      company: NEXG_DOCUMENT_COMPANY,
      createdAt: new Date('2026-12-02T15:30:00Z'),
    });
    expect(r.pages).toBe(1);
    if (out) writeFileSync(join(out, 'expense-day.pdf'), r.bytes);
  }, 30_000);
});
