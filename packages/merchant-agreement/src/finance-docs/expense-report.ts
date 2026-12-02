import type { DocumentCompany } from './company';
import {
  C,
  BODY_BOTTOM,
  BODY_TOP,
  LEFT,
  PAGE_W,
  RIGHT,
  WIDTH,
  day,
  dayRange,
  drawDayTable,
  monthDays,
  nairobiStamp,
  drawCorporateLine,
  drawFootBar,
  drawHeader,
  drawTab,
  drawWatermark,
  finish,
  moneyShort,
  monthName,
  newBook,
  type Canvas,
  type RenderedDocument,
} from './kit';

/**
 * The company expense report: what NexG itself spent in one day or one
 * month, in the house look of the financial report. Page one has the title,
 * four cards (spent, paid, still to pay, how many), spend by category as
 * bars; then every expense in a table that runs onto as many pages as it
 * needs, each with the header and the foot.
 */

export interface ExpenseReportCategory {
  label: string;
  cents: number;
}

export interface ExpenseReportItem {
  /** YYYY-MM-DD. */
  spentOn: string;
  number: string;
  description: string;
  category: string;
  payee: string;
  /** "Paid · M-PESA", "Recorded". */
  status: string;
  cents: number;
}

export interface ExpenseReportDocument {
  /** "EXP-RPT-2026-11" or "EXP-RPT-2026-11-30". */
  reference: string;
  kind: 'day' | 'month';
  /** YYYY-MM-DD, or YYYY-MM for a month. */
  period: string;
  /** YYYY-MM-DD. */
  issueDate: string;
  generatedBy: string;
  spentCents: number;
  paidCents: number;
  unpaidCents: number;
  /** Largest first. */
  categories: ExpenseReportCategory[];
  /** Oldest first. */
  items: ExpenseReportItem[];
  company: DocumentCompany;
  /** When it was made; printed in Nairobi time. Defaults to now. */
  createdAt?: Date;
}

/** The first and last day the report covers. */
function bounds(doc: ExpenseReportDocument): { from: string; to: string } {
  return doc.kind === 'day' ? { from: doc.period, to: doc.period } : monthDays(doc.period);
}

/** "Period: 30 November 2026" or "Period: 1–30 November 2026". */
function periodLine(doc: ExpenseReportDocument): string {
  const { from, to } = bounds(doc);
  return `Period: ${dayRange(from, to)}`;
}

/**
 * Each day of a month (up to the day it was made, for a month still running),
 * with how many expenses, what was spent, paid and still owed that day.
 */
function dayRows(doc: ExpenseReportDocument, created: Date) {
  const { from, to } = bounds(doc);
  const today = new Date(created.getTime() + 3 * 3_600_000).toISOString().slice(0, 10);
  const last = to < today ? to : today;
  const byDay = new Map<string, { n: number; spent: number; paid: number }>();
  for (const item of doc.items) {
    const d = byDay.get(item.spentOn) ?? { n: 0, spent: 0, paid: 0 };
    d.n += 1;
    d.spent += item.cents;
    if (item.status.startsWith('Paid')) d.paid += item.cents;
    byDay.set(item.spentOn, d);
  }
  const rows: { day: string; cells: string[] }[] = [];
  for (let d = from; d <= last; ) {
    const v = byDay.get(d);
    rows.push({
      day: d,
      cells: v
        ? [String(v.n), moneyShort(v.spent), moneyShort(v.paid), moneyShort(v.spent - v.paid)]
        : ['–', '–', '–', '–'],
    });
    const next = new Date(`${d}T12:00:00Z`);
    next.setUTCDate(next.getUTCDate() + 1);
    d = next.toISOString().slice(0, 10);
  }
  return rows;
}

const CENTER = PAGE_W / 2;
const ROW_H = 15;
const HEAD_H = 18;

/** Column left edges and widths for the expense table. */
const COLS = [
  { key: 'date', label: 'Date', w: 56 },
  { key: 'number', label: 'No.', w: 74 },
  { key: 'description', label: 'Description', w: 126 },
  { key: 'category', label: 'Category', w: 84 },
  { key: 'payee', label: 'Paid to', w: 88 },
  { key: 'status', label: 'Status', w: 66 },
  { key: 'amount', label: 'Amount (KES)', w: 57 },
] as const;

/** Text cut to fit a width, with an ellipsis. */
function fit(c: Canvas, value: string, size: number, room: number, bold = false): string {
  const weight = bold ? 'bold' : 'regular';
  const clean = value.replace(/\s+/g, ' ').trim() || '–';
  if (c.width(clean, size, weight) <= room) return clean;
  const chars = [...clean];
  while (chars.length > 1 && c.width(chars.join('') + '...', size, weight) > room) chars.pop();
  return chars.join('').trimEnd() + '...';
}

function periodText(doc: ExpenseReportDocument): string {
  return doc.kind === 'day' ? day(doc.period) : monthName(doc.period);
}

function drawTitle(c: Canvas, doc: ExpenseReportDocument) {
  c.text('EXPENSE REPORT', 24, 181, { size: 31, weight: 'bold' });
  c.text(doc.reference, 24, 201, { size: 14.5, color: C.muted, tracking: 0.6 });
  c.line(350, 166, 350, 201, C.gold, 1.6);
  c.box(368, 167, RIGHT + 1 - 368, 28, {
    fill: C.cream,
    border: C.creamLine,
    borderWidth: 0.8,
    radius: 7,
  });
  c.icon('lock', 382, 173, 16, C.goldText, 2.2);
  c.text('Confidential  •  Management use', 404, 185.5, { size: 11.5, maxWidth: RIGHT - 410 });

  drawTab(c, LEFT + 2, 233, 28);
  c.text(doc.kind === 'day' ? 'Daily company expenses' : 'Monthly company expenses', 51, 249, {
    size: 21,
    weight: 'bold',
  });
  c.text(`${periodLine(doc)}  •  KES`, 51, 265, {
    size: 12,
    color: C.muted,
  });
}

function drawCards(c: Canvas, doc: ExpenseReportDocument) {
  const top = 288;
  const h = 86;
  const gap = 9;
  const w = (WIDTH - gap * 3) / 4;
  const cards = [
    { icon: 'layers' as const, label: ['Total', 'spent'], value: moneyShort(doc.spentCents) },
    { icon: 'check' as const, label: ['Paid'], value: moneyShort(doc.paidCents) },
    { icon: 'coins' as const, label: ['Still to', 'pay'], value: moneyShort(doc.unpaidCents) },
    {
      icon: 'file' as const,
      label: ['Expenses'],
      value: doc.items.length.toLocaleString('en-US'),
    },
  ];
  cards.forEach((card, i) => {
    const x = LEFT + i * (w + gap);
    if (i === 0) {
      c.gradientBox(x, top, w, h, 9, C.cream, C.goldLight);
      c.box(x, top, w, h, { border: C.gold, borderWidth: 1.2, radius: 9 });
    } else {
      c.box(x, top, w, h, { fill: C.cream, border: C.creamLine, borderWidth: 0.9, radius: 9 });
    }
    c.icon(card.icon, x + 14, top + 13, 22, C.goldText, 1.9);
    const labelTop = card.label.length === 1 ? top + 29 : top + 23;
    card.label.forEach((line, j) =>
      c.text(line, x + 44, labelTop + j * 13, { size: 10.5, maxWidth: w - 50 }),
    );
    c.text(card.value, x + 15, top + 70, { size: 21, weight: 'bold', maxWidth: w - 26 });
  });
}

function drawCategories(c: Canvas, doc: ExpenseReportDocument): number {
  drawTab(c, LEFT + 2, 393, 20);
  c.text('Spend by category', 43, 409.5, { size: 19, weight: 'bold' });
  c.line(LEFT, 421, RIGHT, 421, C.gold, 0.9);
  let y = 431;
  if (!doc.categories.length) {
    c.text(`No company expenses were recorded for ${periodText(doc)}.`, 43, y + 20, {
      size: 12,
      color: C.muted,
    });
    return y + 36;
  }
  const max = Math.max(1, ...doc.categories.map((l) => l.cents));
  for (const line of doc.categories) {
    const share = doc.spentCents > 0 ? Math.round((line.cents / doc.spentCents) * 100) : 0;
    c.text(line.label, 30, y + 15, { size: 11.5, maxWidth: 150 });
    const trackX = 190;
    const trackW = 260;
    c.box(trackX, y + 6, trackW, 10, { fill: C.track, radius: 5 });
    const w = Math.max(10, (trackW * line.cents) / max);
    c.gradientBox(trackX, y + 6, w, 10, 5, C.gold, C.goldDeep);
    c.text(`${share}%`, 488, y + 15, { size: 10.5, color: C.muted, align: 'right' });
    c.text(moneyShort(line.cents), RIGHT - 8, y + 15, { size: 11.5, align: 'right' });
    y += 24;
  }
  c.box(LEFT + 1, y + 2, WIDTH - 2, 30, { fill: C.creamDeep, radius: 8 });
  c.text('Total spent', 30, y + 22, { size: 13, weight: 'bold' });
  c.text(`KES ${moneyShort(doc.spentCents)}`, RIGHT - 8, y + 22.5, {
    size: 15,
    weight: 'bold',
    align: 'right',
  });
  return y + 44;
}

function drawTableHead(c: Canvas, y: number): number {
  c.box(LEFT, y, WIDTH, HEAD_H, { fill: C.black, radius: 4 });
  let x = LEFT;
  for (const col of COLS) {
    if (col.key === 'amount') {
      c.text(col.label, x + col.w - 5, y + 12, {
        size: 8,
        weight: 'bold',
        color: C.white,
        align: 'right',
      });
    } else {
      c.text(col.label, x + 5, y + 12, { size: 8, weight: 'bold', color: C.white });
    }
    x += col.w;
  }
  return y + HEAD_H;
}

function drawRow(c: Canvas, item: ExpenseReportItem, y: number, zebra: boolean) {
  if (zebra) c.rect(LEFT, y, WIDTH, ROW_H, C.zebra);
  const values: Record<(typeof COLS)[number]['key'], string> = {
    date: day(item.spentOn, true),
    number: item.number,
    description: item.description,
    category: item.category,
    payee: item.payee,
    status: item.status,
    amount: moneyShort(item.cents),
  };
  let x = LEFT;
  for (const col of COLS) {
    const t = fit(c, values[col.key], 8, col.w - 10);
    if (col.key === 'amount') c.text(t, x + col.w - 5, y + 10.5, { size: 8, align: 'right' });
    else c.text(t, x + 5, y + 10.5, { size: 8 });
    x += col.w;
  }
}

function drawSectionTitle(c: Canvas, title: string, y: number): number {
  drawTab(c, LEFT + 2, y, 20);
  c.text(title, 43, y + 16.5, { size: 19, weight: 'bold' });
  return y + 30;
}

export async function renderExpenseReport(doc: ExpenseReportDocument): Promise<RenderedDocument> {
  const created = doc.createdAt ?? new Date();
  const book = await newBook();
  let c = book.addPage();
  drawHeader(c, doc.company);
  drawTitle(c, doc);
  drawCards(c, doc);
  let y = drawCategories(c, doc);

  /* A month also shows each day, so a quiet day reads as a dash, not a gap. */
  if (doc.kind === 'month') {
    if (y + 30 + 18 + 15 * 3 > BODY_BOTTOM) {
      c = book.addPage();
      drawHeader(c, doc.company);
      y = BODY_TOP + 6;
    }
    y = drawSectionTitle(c, 'Day by day', y);
    const table = drawDayTable(
      c,
      y,
      ['Expenses', 'Spent (KES)', 'Paid (KES)', 'Still to pay (KES)'],
      dayRows(doc, created),
      () => {
        const next = book.addPage();
        drawHeader(next, doc.company);
        return next;
      },
      [
        doc.items.length.toLocaleString('en-US'),
        moneyShort(doc.spentCents),
        moneyShort(doc.paidCents),
        moneyShort(doc.unpaidCents),
      ],
    );
    c = table.c;
    y = table.y + 14;
  }

  if (doc.items.length) {
    const title = 'Every expense';
    /* Start the list on a fresh page when the head and a few rows do not fit. */
    if (y + 30 + HEAD_H + ROW_H * 3 > BODY_BOTTOM) {
      c = book.addPage();
      drawHeader(c, doc.company);
      y = BODY_TOP + 6;
    }
    y = drawSectionTitle(c, title, y);
    y = drawTableHead(c, y);
    doc.items.forEach((item, i) => {
      if (y + ROW_H > BODY_BOTTOM) {
        c = book.addPage();
        drawHeader(c, doc.company);
        y = drawSectionTitle(c, `${title} (continued)`, BODY_TOP + 6);
        y = drawTableHead(c, y);
      }
      drawRow(c, item, y, i % 2 === 1);
      y += ROW_H;
    });
    if (y + 26 > BODY_BOTTOM) {
      c = book.addPage();
      drawHeader(c, doc.company);
      y = BODY_TOP + 6;
    }
    c.line(LEFT, y + 2, RIGHT, y + 2, C.gold, 0.9);
    c.text('Total', LEFT + 5, y + 17, { size: 10, weight: 'bold' });
    c.text(moneyShort(doc.spentCents), RIGHT - 5, y + 17, {
      size: 10,
      weight: 'bold',
      align: 'right',
    });
  }

  const pages = book.pages.length;
  book.pages.forEach((page, i) => {
    if (i === pages - 1) drawWatermark(page, 492, 700, 80);
    drawFootBar(page, 788, 10);
    page.text(`NEXG FINANCE  •  CONFIDENTIAL  •  PAGE ${i + 1} OF ${pages}`, CENTER, 816, {
      size: 10,
      weight: 'bold',
      tracking: 1.6,
      align: 'center',
    });
    drawCorporateLine(page, doc.company, 830);
  });
  /* Who printed it, under the title block on page one. */
  book.pages[0]!.text(
    `Generated ${nairobiStamp(created)} (Nairobi time) by ${doc.generatedBy}`,
    51,
    279,
    { size: 8, color: C.muted, maxWidth: 520 },
  );
  /* Every later page carries the period and when it was made under its header. */
  book.pages
    .slice(1)
    .forEach((page) =>
      page.text(
        `Expense report  •  ${periodLine(doc)}  •  Generated ${nairobiStamp(created)}`,
        RIGHT,
        BODY_TOP - 4,
        { size: 8, color: C.muted, align: 'right', maxWidth: WIDTH },
      ),
    );

  return finish(book, {
    title: `Expense Report ${doc.reference}`,
    subject: `Company expenses for ${periodText(doc)}`,
    reference: doc.reference,
    createdAt: created,
    company: doc.company,
  });
}
