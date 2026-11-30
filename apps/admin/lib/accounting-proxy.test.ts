import { describe, expect, it, vi } from 'vitest';

import { accountingAccessFor } from './accounting-access';
import { proxyAccounting } from './accounting-proxy';
import { navFor } from './console-nav';

const admin = 'https://admin.example';
const session = { token: 'user-session', access: 'full' } as const;
const full = { role_key: 'finance', module_key: 'finance', level: 'full' };
const view = { role_key: 'ops', module_key: 'finance', level: 'view' };
const globalGrant = { city_id: null, expires_at: null, role: { key: 'finance' } };

describe('Accounting access', () => {
  it('requires a current global Finance grant on the same role', () => {
    expect(accountingAccessFor([globalGrant], [full])).toBe('full');
    expect(accountingAccessFor([globalGrant], [{ ...full, level: 'view_invoices' }])).toBeNull();
    expect(
      accountingAccessFor(
        [{ ...globalGrant, expires_at: '2025-01-01' }],
        [full],
        Date.UTC(2025, 1, 1),
      ),
    ).toBeNull();
    expect(
      accountingAccessFor(
        [
          { ...globalGrant, city_id: 'Nairobi' },
          { ...globalGrant, role: { key: 'ops' } },
        ],
        [full, view],
      ),
    ).toBe('view');
  });

  it('places Accounting in its own top-level entry only for authorized staff', () => {
    expect(navFor(new Set(['finance'])).some((g) => g.key === 'accounting')).toBe(false);
    expect(
      navFor(new Set(['finance:company-wide'])).find((g) => g.key === 'accounting')?.href,
    ).toBe('/accounting');
  });
});

describe('Accounting workspace', () => {
  it('forwards the original mutation once, preserving idempotency and native errors', async () => {
    const request = new Request(admin + '/accounting/workspace/api/journal?q=1&q=2', {
      method: 'PATCH',
      body: '{"memo":"review"}',
      headers: {
        origin: admin,
        'content-type': 'application/json',
        authorization: 'ignored',
        cookie: 'ignored',
        'x-nexg-staff-id': 'ignored',
        'idempotency-key': 'journal-key',
      },
    });
    const send = vi.fn<typeof fetch>(async (url, init) => {
      expect(String(url)).toBe(
        'https://booking.nexgapp.com/accounting-runtime/api/journal?q=1&q=2',
      );
      const headers = new Headers(init?.headers);
      expect(headers.get('authorization')).toBe('Bearer user-session');
      expect(headers.get('cookie')).toBeNull();
      expect(headers.get('x-nexg-staff-id')).toBeNull();
      expect(headers.get('idempotency-key')).toBe('journal-key');
      expect(init?.method).toBe('PATCH');
      expect(await new Response(init?.body).text()).toBe('{"memo":"review"}');
      return Response.json(
        { error: 'Period closed' },
        { status: 409, headers: { 'set-cookie': 'ignored' } },
      );
    });
    const result = await proxyAccounting(request, ['api', 'journal'], session, send);
    expect(result.status).toBe(409);
    expect(await result.json()).toEqual({ error: 'Period closed' });
    expect(result.headers.get('set-cookie')).toBeNull();
    expect(send).toHaveBeenCalledTimes(1);
  });

  it('blocks a write without the full grant or a same-origin request', async () => {
    const send = vi.fn<typeof fetch>();
    for (const origin of ['', 'https://elsewhere.example', admin]) {
      const req = new Request(admin + '/accounting/workspace/api', {
        method: 'POST',
        headers: { origin },
      });
      const result = await proxyAccounting(
        req,
        ['api'],
        { ...session, access: origin === admin ? 'view' : 'full' },
        send,
      );
      expect(result.status).toBe(403);
    }
    expect(send).not.toHaveBeenCalled();
  });

  it('serves the native index in the Admin frame and streams binary exports', async () => {
    const req = new Request(admin + '/accounting/workspace');
    const index = await proxyAccounting(
      req,
      [],
      session,
      async () =>
        new Response('<div id="root"></div>', { headers: { 'content-type': 'text/html' } }),
    );
    expect(index.headers.get('content-security-policy')).toContain("frame-ancestors 'self'");
    expect(index.headers.get('x-frame-options')).toBe('SAMEORIGIN');
    expect(await index.text()).toContain('id="root"');
    const bytes = new Uint8Array([0, 127, 254]);
    const file = await proxyAccounting(
      req,
      ['api', 'document'],
      session,
      async () =>
        new Response(bytes, {
          headers: {
            'content-type': 'application/pdf',
            'content-disposition': 'attachment; filename="ledger.pdf"',
          },
        }),
    );
    expect(file.headers.get('content-disposition')).toContain('ledger.pdf');
    expect(new Uint8Array(await file.arrayBuffer())).toEqual(bytes);
  });

  it('allows a view grant to check or export documents with a same-origin POST', async () => {
    const send = vi.fn<typeof fetch>(async () => Response.json({ ok: true }));
    for (const path of [
      'api/accounting-document-check',
      'api/invoice-draft-transfers/preview',
      'api/invoice-draft-transfers/export',
      'api/invoice-document-archive',
    ]) {
      const req = new Request(admin + '/accounting/workspace/' + path, {
        method: 'POST',
        headers: { origin: admin },
        body: '{}',
      });
      expect(
        (await proxyAccounting(req, path.split('/'), { ...session, access: 'view' }, send)).status,
      ).toBe(200);
    }
    for (const [path, origin] of [
      ['api/invoice-draft-transfers/import', admin],
      ['api/invoice-document-delivery', admin],
      ['api/invoice-draft-transfers/export', 'https://elsewhere.example'],
    ] as const) {
      const req = new Request(admin + '/accounting/workspace/' + path, {
        method: 'POST',
        headers: { origin },
      });
      expect(
        (await proxyAccounting(req, path.split('/'), { ...session, access: 'view' }, send)).status,
      ).toBe(403);
    }
    expect(send).toHaveBeenCalledTimes(4);
  });

  it('keeps the user token inside the accounting service namespace', async () => {
    const req = new Request(admin + '/accounting/workspace');
    const send = vi.fn<typeof fetch>(async () => Response.redirect('https://other.example', 307));
    expect((await proxyAccounting(req, ['..'], session, send)).status).toBe(400);
    expect(send).not.toHaveBeenCalled();
    expect((await proxyAccounting(req, [], session, send)).status).toBe(502);
    expect(send.mock.calls[0]?.[1]?.redirect).toBe('manual');
  });

  it('uses the browser-facing Host when Next normalizes its internal request URL', async () => {
    const path = ['api', 'invoice-draft-transfers', 'export'];
    const send = vi.fn<typeof fetch>(async () => Response.json({ ok: true }));
    const post = (headers: Record<string, string>) =>
      proxyAccounting(
        new Request('http://localhost:3000/accounting/workspace/' + path.join('/'), {
          method: 'POST',
          headers,
        }),
        path,
        { ...session, access: 'view' },
        send,
      );
    expect((await post({ host: 'portal.example', origin: 'https://portal.example' })).status).toBe(
      200,
    );
    expect((await post({ host: '127.0.0.1:3000', origin: 'http://127.0.0.1:3000' })).status).toBe(
      200,
    );
    expect((await post({ host: 'portal.example' })).status).toBe(403);
    expect((await post({ host: 'portal.example', origin: 'http://portal.example' })).status).toBe(
      403,
    );
    expect(
      (
        await post({
          host: 'portal.example',
          origin: 'https://different.example',
          'x-forwarded-host': 'different.example',
        })
      ).status,
    ).toBe(403);
    expect(send).toHaveBeenCalledTimes(2);
  });
});
