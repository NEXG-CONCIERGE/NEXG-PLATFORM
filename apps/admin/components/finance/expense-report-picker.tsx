'use client';

import { cn } from '@nexg/ui';
import { Download, FileSpreadsheet, Printer } from 'lucide-react';
import { useState } from 'react';

/**
 * Company expense report: pick a day or a month, then open the branded PDF
 * to print, save it, or take the same expenses as a CSV.
 */
export function ExpenseReportPicker({ today }: { today: string }) {
  const [kind, setKind] = useState<'day' | 'month'>('month');
  const [dayValue, setDayValue] = useState(today);
  const [monthValue, setMonthValue] = useState(today.slice(0, 7));
  const period = kind === 'day' ? dayValue : monthValue;
  const ready = kind === 'day' ? /^\d{4}-\d{2}-\d{2}$/.test(period) : /^\d{4}-\d{2}$/.test(period);
  const href = `/finance/office/report?kind=${kind}&period=${encodeURIComponent(period)}`;
  const link =
    'border-border text-ink hover:border-gold hover:text-gold-text inline-flex items-center gap-1.5 rounded-lg border bg-white px-3 py-1.5 text-[0.75rem] font-bold transition-colors';
  const off = 'pointer-events-none opacity-50';

  return (
    <div className="border-border rounded-xl border bg-white p-4">
      <p className="text-[0.875rem] font-extrabold">Company Expense Report</p>
      <p className="text-muted mt-0.5 text-[0.75rem]">
        What NexG spent in a day or a month: the total, spend by category and every expense recorded
        here. Cancelled and turned-down expenses are left out.
      </p>
      <div className="mt-3 flex flex-wrap items-center gap-3">
        <div role="radiogroup" aria-label="Report for" className="bg-bg flex rounded-lg p-0.5">
          {(['day', 'month'] as const).map((k) => (
            <button
              key={k}
              type="button"
              role="radio"
              aria-checked={kind === k}
              onClick={() => setKind(k)}
              className={cn(
                'rounded-md px-3 py-1 text-[0.75rem] font-bold',
                kind === k ? 'text-ink bg-white shadow-sm' : 'text-muted',
              )}
            >
              {k === 'day' ? 'One day' : 'One month'}
            </button>
          ))}
        </div>
        {kind === 'day' ? (
          <input
            type="date"
            aria-label="Day"
            value={dayValue}
            max={today}
            onChange={(e) => setDayValue(e.target.value)}
            className="border-border rounded-lg border px-2.5 py-1.5 text-[0.8125rem]"
          />
        ) : (
          <input
            type="month"
            aria-label="Month"
            value={monthValue}
            max={today.slice(0, 7)}
            onChange={(e) => setMonthValue(e.target.value)}
            className="border-border rounded-lg border px-2.5 py-1.5 text-[0.8125rem]"
          />
        )}
        <span className="flex flex-wrap items-center gap-2">
          <a
            href={href}
            target="_blank"
            rel="noopener"
            aria-disabled={!ready}
            className={cn(link, !ready && off)}
          >
            <Printer className="h-3.5 w-3.5" aria-hidden />
            Print
          </a>
          <a href={`${href}&download=1`} aria-disabled={!ready} className={cn(link, !ready && off)}>
            <Download className="h-3.5 w-3.5" aria-hidden />
            PDF
          </a>
          <a href={`${href}&format=csv`} aria-disabled={!ready} className={cn(link, !ready && off)}>
            <FileSpreadsheet className="h-3.5 w-3.5" aria-hidden />
            CSV
          </a>
        </span>
      </div>
    </div>
  );
}
