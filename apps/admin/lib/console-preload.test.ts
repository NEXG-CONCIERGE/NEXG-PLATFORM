import { describe, expect, it } from 'vitest';

import { CONSOLE_NAV } from './console-nav';
import { mayPreload } from './console-preload';

describe('which sidebar links may load ahead of the click', () => {
  it('allows ordinary console pages, with or without a tab', () => {
    expect(mayPreload('/')).toBe(true);
    expect(mayPreload('/operations')).toBe(true);
    expect(mayPreload('/merchants?tab=directory')).toBe(true);
    expect(mayPreload('/customers?tab=accounts')).toBe(true);
  });

  it('never preloads a page whose render records that someone read it', () => {
    expect(mayPreload('/messaging/stays')).toBe(false);
    expect(mayPreload('/messaging/stays?id=1')).toBe(false);
    expect(mayPreload('/customers/3f0c')).toBe(false);
  });

  it('never preloads a download, an API route or the accounting workspace', () => {
    expect(mayPreload('/riders/export')).toBe(false);
    expect(mayPreload('/finance/invoices/12/pdf')).toBe(false);
    expect(mayPreload('/finance/office/report')).toBe(false);
    expect(mayPreload('/api/still-here')).toBe(false);
    expect(mayPreload('/accounting/workspace/admin/accounting')).toBe(false);
  });

  it('never preloads another site', () => {
    expect(mayPreload('https://example.com/')).toBe(false);
    expect(mayPreload('//example.com/')).toBe(false);
  });

  it('keeps every sidebar link that records a read out of preloading', () => {
    const hrefs = CONSOLE_NAV.flatMap((group) =>
      group.href ? [group.href] : group.items.map((item) => item.href),
    );
    expect(hrefs.length).toBeGreaterThan(50);
    for (const href of hrefs) {
      const path = href.split('?')[0]!;
      if (path === '/messaging/stays' || path.startsWith('/customers/')) {
        expect(mayPreload(href)).toBe(false);
      }
    }
  });
});
