import type { ReactNode } from 'react';
import { renderToStaticMarkup } from 'react-dom/server';
import { expect, it, vi } from 'vitest';

import AccountingPage from './page';

vi.mock('@/components/console-shell', () => ({
  ConsoleShell: ({ children }: { children: ReactNode }) => <main>{children}</main>,
}));
vi.mock('@/lib/staff', () => ({ requireStaff: async () => ({ accountingAccess: 'view' }) }));

it('opens the company books without an example link', async () => {
  const html = renderToStaticMarkup(await AccountingPage({}));
  expect(html).toContain('src="/accounting/workspace/admin/accounting/overview"');
  expect(html).not.toContain('example');
});

it('opens the separate example by explicit URL with a link back to company books', async () => {
  const html = renderToStaticMarkup(await AccountingPage({ searchParams: { example: 'orders' } }));
  expect(html).toContain('src="/accounting/example-workspace/admin/accounting/order-settlements"');
  expect(html).toContain('href="/accounting"');
  expect(html).toContain('Back to company books');
});
