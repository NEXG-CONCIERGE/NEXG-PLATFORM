import type { ReactNode } from 'react';
import { renderToStaticMarkup } from 'react-dom/server';
import { expect, it, vi } from 'vitest';

import AccountingPage from './page';

vi.mock('@/components/console-shell', () => ({
  ConsoleShell: ({ children }: { children: ReactNode }) => <main>{children}</main>,
}));
const grant = vi.hoisted(() => ({ level: 'full' }));
vi.mock('@/lib/staff', () => ({ requireStaff: async () => ({ accountingAccess: grant.level }) }));

it('opens the company books without an example link', async () => {
  const html = renderToStaticMarkup(await AccountingPage({}));
  expect(html).toContain('src="/accounting/workspace/admin/accounting/overview"');
  expect(html).not.toContain('example');
});

it('refuses a direct Settings link when the user only has company-wide view access', async () => {
  grant.level = 'view';
  try {
    await expect(AccountingPage({ searchParams: { tab: 'settings' } })).rejects.toThrow(
      'NEXT_REDIRECT',
    );
  } finally {
    grant.level = 'full';
  }
});

it('opens the separate example by explicit URL with a link back to company books', async () => {
  const html = renderToStaticMarkup(await AccountingPage({ searchParams: { example: 'orders' } }));
  expect(html).toContain('src="/accounting/example-workspace/admin/accounting/order-settlements"');
  expect(html).toContain('href="/accounting"');
  expect(html).toContain('Back to company books');
});

it.each([
  ['customers', 'customers'],
  ['vendors', 'vendors'],
  ['general-ledger', 'accounting'],
  ['reporting', 'reporting'],
  ['configurations', 'configurations'],
  ['settings', 'settings'],
  ['order-settlements', 'order-settlements'],
  ['unknown', 'overview'],
])('opens the authorized native company book for %s', async (tab, slug) => {
  const html = renderToStaticMarkup(await AccountingPage({ searchParams: { tab } }));
  expect(html).toContain('src="/accounting/workspace/admin/accounting/' + slug + '"');
  expect(html).not.toContain('/accounting/example-workspace');
});
