import { documentCompany, renderExpenseReport } from '@nexg/merchant-agreement/documents';
import { NextResponse, type NextRequest } from 'next/server';

import {
  expenseCsvRows,
  expensePeriod,
  statusText,
  summarise,
  type ExpenseReportRow,
} from '@/lib/expense-report';
import { todayInNairobi, toCsv } from '@/lib/portal';
import { requireModule, requireStaff } from '@/lib/staff';
import { createClient } from '@/lib/supabase/server';

export const dynamic = 'force-dynamic';

/**
 * The company expense report for one day or one month:
 *   /finance/office/report?kind=day&period=2026-11-30
 *   /finance/office/report?kind=month&period=2026-11
 * As a branded PDF (opens to view or print; &download=1 saves it), or with
 * &format=csv as a spreadsheet. One read of fin_office_expense by its
 * spent_on index; the table's own rules decide who sees the rows.
 */
export async function GET(request: NextRequest) {
  /* A link prefetch is not a download: answer it empty and read nothing. */
  if (request.headers.get('next-router-prefetch') || request.headers.get('rsc')) {
    return new NextResponse(null, { status: 204 });
  }
  const staff = await requireStaff();
  if (!staff.modules.some((m) => m.key === 'office_finance' || m.key === 'finance')) {
    requireModule(staff, 'office_finance');
  }
  const sp = request.nextUrl.searchParams;
  const period = expensePeriod(sp.get('kind'), sp.get('period'));
  if (!period) {
    return text('Pick a day (YYYY-MM-DD) or a month (YYYY-MM).', 400);
  }
  if (period.from > todayInNairobi()) {
    return text('That period has not started yet.', 400);
  }

  const supabase = createClient();
  const { data, error } = await supabase
    .from('fin_office_expense')
    .select(
      'number, spent_on, description, category, payee, amount_cents, status, payment_method, payment_reference, paid_on',
    )
    .gte('spent_on', period.from)
    .lte('spent_on', period.to)
    .in('status', ['approved', 'submitted', 'paid'])
    .order('spent_on')
    .limit(5000);
  if (error) return text(`Could not read the expenses: ${error.message}`, 400);

  const summary = summarise((data ?? []) as ExpenseReportRow[]);
  const name = `NexG-Expense-Report-${period.key}`;

  /* The same expenses for the screen, so staff see the day before they print it. */
  if (sp.get('format') === 'json') {
    return NextResponse.json(
      {
        spentCents: summary.spentCents,
        paidCents: summary.paidCents,
        unpaidCents: summary.unpaidCents,
        items: summary.items.map((r) => ({
          number: r.number,
          spentOn: r.spent_on,
          description: r.description,
          category: summary.categories.find((c) => c.key === r.category)?.label ?? r.category,
          payee: r.payee,
          status: statusText(r),
          cents: Number(r.amount_cents),
        })),
      },
      { headers: { 'cache-control': 'private, no-store' } },
    );
  }

  if (sp.get('format') === 'csv') {
    /* A byte-order mark first, so Excel reads the shillings and names as UTF-8. */
    return new NextResponse(String.fromCharCode(0xfeff) + toCsv(expenseCsvRows(summary)), {
      headers: {
        'content-type': 'text/csv; charset=utf-8',
        'content-disposition': `attachment; filename="${name}.csv"`,
        'cache-control': 'private, no-store',
      },
    });
  }

  /* The letterhead phone is Finance's to read; without it the default company block prints. */
  const letterhead = await Promise.resolve(supabase.rpc('rpc_fin_letterhead')).catch(() => null);
  const phone = (letterhead?.data as { phone?: string | null } | null)?.phone ?? null;
  try {
    const doc = await renderExpenseReport({
      reference: `EXP-RPT-${period.key}`,
      kind: period.kind,
      period: period.key,
      issueDate: todayInNairobi(),
      generatedBy: staff.displayName,
      spentCents: summary.spentCents,
      paidCents: summary.paidCents,
      unpaidCents: summary.unpaidCents,
      categories: summary.categories.map((c) => ({ label: c.label, cents: c.cents })),
      items: summary.items.map((r) => ({
        spentOn: r.spent_on,
        number: r.number,
        description: r.description,
        category: summary.categories.find((c) => c.key === r.category)?.label ?? r.category,
        payee: r.payee,
        status: statusText(r),
        cents: Number(r.amount_cents),
      })),
      company: documentCompany(phone),
    });
    const download = sp.get('download') === '1';
    return new NextResponse(Buffer.from(doc.bytes), {
      headers: {
        'content-type': 'application/pdf',
        'content-disposition': `${download ? 'attachment' : 'inline'}; filename="${name}.pdf"`,
        'cache-control': 'private, no-store',
      },
    });
  } catch (e) {
    return text(`Could not make the PDF: ${(e as Error).message}`, 500);
  }
}

function text(message: string, status: number) {
  return new NextResponse(message, {
    status,
    headers: { 'content-type': 'text/plain; charset=utf-8', 'cache-control': 'no-store' },
  });
}
