'use client';

import { cn } from '@nexg/ui';
import { Download, FileSpreadsheet, Printer } from 'lucide-react';
import { useEffect, useState } from 'react';

const LINK =
  'border-border text-ink hover:border-gold hover:text-gold-text inline-flex items-center gap-1.5 rounded-lg border bg-white px-3 py-1.5 text-[0.75rem] font-bold transition-colors';
const OFF = 'pointer-events-none opacity-50';

interface DayItem {
  number: string;
  description: string;
  category: string;
  payee: string;
  status: string;
  cents: number;
}

interface DayView {
  spentCents: number;
  paidCents: number;
  unpaidCents: number;
  items: DayItem[];
}

const kes = (cents: number) =>
  `KES ${(cents / 100).toLocaleString('en-US', { maximumFractionDigits: 2 })}`;

function dayLabel(day: string): string {
  return new Date(`${day}T12:00:00Z`).toLocaleDateString('en-GB', {
    weekday: 'long',
    day: 'numeric',
    month: 'long',
    year: 'numeric',
    timeZone: 'UTC',
  });
}

function monthLabel(month: string): string {
  return new Date(`${month}-01T12:00:00Z`).toLocaleDateString('en-GB', {
    month: 'long',
    year: 'numeric',
    timeZone: 'UTC',
  });
}

/** "1 – 30 November 2026" for a YYYY-MM month. */
function monthRange(month: string): string {
  const [y, m] = month.split('-').map(Number) as [number, number];
  const last = new Date(Date.UTC(y, m, 0)).getUTCDate();
  return `1 – ${last} ${monthLabel(month)}`;
}

function Links({ href, ready, what }: { href: string; ready: boolean; what: string }) {
  return (
    <span className="flex flex-wrap items-center gap-2">
      <a
        href={href}
        target="_blank"
        rel="noopener"
        aria-disabled={!ready}
        aria-label={`Print the ${what}`}
        className={cn(LINK, !ready && OFF)}
      >
        <Printer className="h-3.5 w-3.5" aria-hidden />
        Print
      </a>
      <a
        href={`${href}&download=1`}
        aria-disabled={!ready}
        aria-label={`Download the ${what} as a PDF`}
        className={cn(LINK, !ready && OFF)}
      >
        <Download className="h-3.5 w-3.5" aria-hidden />
        PDF
      </a>
      <a
        href={`${href}&format=csv`}
        aria-disabled={!ready}
        aria-label={`Download the ${what} as a CSV`}
        className={cn(LINK, !ready && OFF)}
      >
        <FileSpreadsheet className="h-3.5 w-3.5" aria-hidden />
        CSV
      </a>
    </span>
  );
}

/**
 * Company expense reports. The daily one comes first and opens on today, with
 * that day's expenses listed, so it can be printed and submitted at the end of
 * the day; the monthly one is below. Both PDFs print the period and when they
 * were made.
 */
export function ExpenseReportPicker({ today }: { today: string }) {
  const [dayValue, setDayValue] = useState(today);
  const [monthValue, setMonthValue] = useState(today.slice(0, 7));
  const dayReady = /^\d{4}-\d{2}-\d{2}$/.test(dayValue) && dayValue <= today;
  const monthReady = /^\d{4}-\d{2}$/.test(monthValue) && monthValue <= today.slice(0, 7);
  const dayHref = `/finance/office/report?kind=day&period=${encodeURIComponent(dayValue)}`;
  const monthHref = `/finance/office/report?kind=month&period=${encodeURIComponent(monthValue)}`;

  const [view, setView] = useState<DayView | null>(null);
  const [state, setState] = useState<'loading' | 'ready' | 'error'>('loading');
  useEffect(() => {
    if (!dayReady) return;
    let live = true;
    setState('loading');
    fetch(`${dayHref}&format=json`, { cache: 'no-store' })
      .then(async (r) => {
        if (!r.ok) throw new Error(await r.text());
        return (await r.json()) as DayView;
      })
      .then((v) => {
        if (!live) return;
        setView(v);
        setState('ready');
      })
      .catch(() => live && setState('error'));
    return () => {
      live = false;
    };
  }, [dayHref, dayReady]);

  return (
    <div className="grid gap-3">
      <div className="border-border rounded-xl border bg-white p-4">
        <p className="text-[0.875rem] font-extrabold">Daily Expense Report</p>
        <p className="text-muted mt-0.5 text-[0.75rem]">
          What NexG spent on one day: the totals and every expense, as a dated PDF to submit at the
          end of the day. Cancelled and turned-down expenses are left out.
        </p>
        <div className="mt-3 flex flex-wrap items-center gap-3">
          <input
            type="date"
            aria-label="Day"
            value={dayValue}
            max={today}
            onChange={(e) => setDayValue(e.target.value)}
            className="border-border rounded-lg border px-2.5 py-1.5 text-[0.8125rem]"
          />
          {dayValue !== today ? (
            <button
              type="button"
              onClick={() => setDayValue(today)}
              className="text-gold-text text-[0.75rem] font-bold"
            >
              Today
            </button>
          ) : null}
          <Links href={dayHref} ready={dayReady} what="daily expense report" />
        </div>
        {dayReady ? (
          <div className="mt-3">
            <p className="text-[0.8125rem] font-bold">
              {dayLabel(dayValue)}
              {dayValue === today ? (
                <span className="text-muted-light ml-1.5 text-[0.6875rem]">today, so far</span>
              ) : null}
            </p>
            {state === 'loading' && !view ? (
              <p className="text-muted mt-1 text-[0.75rem]">Reading the day’s expenses…</p>
            ) : state === 'error' ? (
              <p className="mt-1 text-[0.75rem] text-red-700">
                Could not read the day’s expenses. The PDF and CSV links still work.
              </p>
            ) : view && view.items.length === 0 ? (
              <p className="text-muted mt-1 text-[0.75rem]">No expenses recorded on this day.</p>
            ) : view ? (
              <>
                <p className="text-muted mt-0.5 text-[0.75rem]">
                  {view.items.length} {view.items.length === 1 ? 'expense' : 'expenses'} ·{' '}
                  {kes(view.spentCents)} spent · {kes(view.paidCents)} paid ·{' '}
                  {kes(view.unpaidCents)} still to pay
                </p>
                <div className="mt-2 overflow-x-auto">
                  <table className="w-full text-left text-[0.75rem]">
                    <thead className="text-muted">
                      <tr>
                        <th className="py-1 pr-3 font-semibold">Date</th>
                        <th className="py-1 pr-3 font-semibold">No.</th>
                        <th className="py-1 pr-3 font-semibold">Description</th>
                        <th className="py-1 pr-3 font-semibold">Category</th>
                        <th className="py-1 pr-3 font-semibold">Paid to</th>
                        <th className="py-1 pr-3 font-semibold">Status</th>
                        <th className="py-1 text-right font-semibold">Amount</th>
                      </tr>
                    </thead>
                    <tbody className="divide-border divide-y">
                      {view.items.map((item) => (
                        <tr key={item.number}>
                          <td className="whitespace-nowrap py-1 pr-3">{dayValue}</td>
                          <td className="whitespace-nowrap py-1 pr-3">{item.number}</td>
                          <td className="py-1 pr-3">{item.description}</td>
                          <td className="py-1 pr-3">{item.category}</td>
                          <td className="py-1 pr-3">{item.payee}</td>
                          <td className="whitespace-nowrap py-1 pr-3">{item.status}</td>
                          <td className="whitespace-nowrap py-1 text-right">{kes(item.cents)}</td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              </>
            ) : null}
          </div>
        ) : null}
      </div>

      <div className="border-border rounded-xl border bg-white p-4">
        <p className="text-[0.875rem] font-extrabold">Monthly Expense Report</p>
        <p className="text-muted mt-0.5 text-[0.75rem]">
          The whole month: totals, spend by category, a day-by-day table and every expense.
        </p>
        <div className="mt-3 flex flex-wrap items-center gap-3">
          <input
            type="month"
            aria-label="Month"
            value={monthValue}
            max={today.slice(0, 7)}
            onChange={(e) => setMonthValue(e.target.value)}
            className="border-border rounded-lg border px-2.5 py-1.5 text-[0.8125rem]"
          />
          {monthReady ? (
            <span className="text-muted text-[0.75rem]">{monthRange(monthValue)}</span>
          ) : null}
          <Links href={monthHref} ready={monthReady} what="monthly expense report" />
        </div>
      </div>
    </div>
  );
}
