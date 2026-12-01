#!/usr/bin/env node
/*
 * `pnpm db:types` runs this on the generated types after Prettier has formatted
 * them: `node scripts/drop-monthly-partitions.mjs <file>` rewrites the file
 * without the monthly partitions of a partitioned table (`qr_scan_2026_11` and
 * so on) and leaves everything else as it was. It runs after Prettier because
 * the Supabase CLI prints its types unformatted, and Prettier's layout (one
 * `name: {` line per table, closed by `};` at the same indent) is what this
 * reads. Removing whole blocks keeps that layout, so Prettier has nothing left
 * to change.
 *
 * Why: the migrations keep `qr_scan` partitions from last month onward, named
 * by month, so the generated names shift on the first of every month. The
 * committed types file then went stale on the 1st, and CI's "Check generated
 * types are current" step failed on every branch until someone renamed the
 * keys (1 Dec 2026, mukabwadm-ux/nexg#264).
 *
 * Nothing reads a monthly partition by name: everything goes through the
 * parent table, and the partitions have row security on and no grants for anon
 * or authenticated (migration 20260101017500). The default partition
 * (`qr_scan_overflow`) keeps a fixed name, so it stays.
 *
 * A table is a monthly partition when its name is another table's name plus
 * `_YYYY_MM`.
 */
import { readFileSync, writeFileSync } from 'node:fs';

const file = process.argv[2];
if (!file) {
  console.error('Usage: node scripts/drop-monthly-partitions.mjs <generated types file>');
  process.exit(1);
}
const input = readFileSync(file, 'utf8');
if (!input.includes('export type Database')) {
  console.error(`drop-monthly-partitions: ${file} is not generated Supabase types.`);
  process.exit(1);
}

const lines = input.split(/\r?\n/);
const block = /^(\s*)([a-z0-9_]+): \{$/;
const monthly = /^([a-z0-9_]+)_\d{4}_(0[1-9]|1[0-2])$/;
const names = new Set(lines.map((line) => block.exec(line)?.[2]).filter(Boolean));

const kept = [];
let closing = null;
for (const line of lines) {
  if (closing) {
    if (line === closing) closing = null;
    continue;
  }
  const open = block.exec(line);
  const parent = open && monthly.exec(open[2]);
  if (parent && names.has(parent[1])) {
    closing = `${open[1]}};`;
    continue;
  }
  kept.push(line);
}
if (closing) {
  console.error(
    `drop-monthly-partitions: a partition block in ${file} never closed; is it formatted by Prettier?`,
  );
  process.exit(1);
}
writeFileSync(file, kept.join('\n'));
