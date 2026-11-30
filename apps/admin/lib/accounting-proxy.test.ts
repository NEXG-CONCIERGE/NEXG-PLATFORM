import { describe, expect, it, vi } from 'vitest';

import { accountingAccessFor } from './accounting-access';
import { proxyAccounting } from './accounting-proxy';
import { activeHref, navFor } from './console-nav';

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

  it('shows and highlights Accounting destinations only for company-wide Finance grants', () => {
    expect(navFor(new Set(['finance'])).some((g) => g.key === 'accounting')).toBe(false);
    const reader = navFor(new Set(['finance:company-wide'])).find(
      (group) => group.key === 'accounting',
    )!;
    expect(reader.items.some((item) => item.label === 'Settings')).toBe(false);
    const items = navFor(new Set(['finance:company-wide', 'finance:company-wide:full'])).find(
      (group) => group.key === 'accounting',
    )!.items;
    expect(items.map((item) => item.label)).toEqual([
      'Overview',
      'Customers',
      'Vendors',
      'General ledger',
      'Reporting',
      'Configurations',
      'Settings',
      'Orders and merchant settlements',
    ]);
    expect(activeHref(items, '/accounting', null)).toBe('/accounting');
    for (const { href } of items.slice(1)) {
      const tab = new URL(href, admin).searchParams.get('tab');
      expect(activeHref(items, '/accounting', tab)).toBe(href);
    }
  });
});

describe('Native Aureus proxy', () => {
  const viewer = { ...session, access: 'view' } as const;
  const mount = '/accounting/workspace';
  const demo = '/accounting/example-workspace';
  const post = (path: string, headers: Record<string, string> = {}) =>
    new Request(admin + path, {
      method: 'POST',
      headers: { origin: admin, ...headers },
      body: '{"components":[]}',
    });

  it('forwards only the current native session, verified bearer and Livewire CSRF headers', async () => {
    const path = ['livewire-2bd689be', 'update'];
    const req = post(mount + '/' + path.join('/') + '?a=1&a=2', {
      cookie:
        'sb-auth=secret; nexg_aureus_session=encrypted%3D; nexg_aureus_xsrf=token%3D; nexg_aureus_demo_session=other',
      authorization: 'ignore',
      'x-nexg-staff-id': 'ignore',
      'x-livewire': '',
      'x-csrf-token': 'csrf',
      'x-requested-with': 'XMLHttpRequest',
      'content-type': 'application/json',
      'x-forwarded-host': 'ignore',
      referer: admin + mount + '/admin/accounting/overview',
    });
    const send = vi.fn<typeof fetch>(async (url, init) => {
      expect(String(url)).toBe(
        'https://booking.nexgapp.com/aureus-accounting/livewire-2bd689be/update?a=1&a=2',
      );
      const h = new Headers(init?.headers);
      expect(h.get('authorization')).toBe('Bearer user-session');
      expect(h.get('x-nexg-staff-id')).toBeNull();
      expect(h.get('cookie')).toBe('nexg_accounting_session=encrypted%3D; XSRF-TOKEN=token%3D');
      expect(h.get('x-livewire')).toBe('');
      expect(h.get('x-csrf-token')).toBe('csrf');
      expect(h.get('x-forwarded-host')).toBe('control.nexgapp.com');
      expect(h.get('x-forwarded-prefix')).toBe(mount);
      expect(h.get('referer')).toBe(
        'https://control.nexgapp.com' + mount + '/admin/accounting/overview',
      );
      expect(await new Response(init?.body).text()).toBe('{"components":[]}');
      return Response.json({ message: 'Page expired' }, { status: 419 });
    });
    const result = await proxyAccounting(req, 'books', path, viewer, send);
    expect(result.status).toBe(419);
    expect(await result.json()).toEqual({ message: 'Page expired' });
    expect(send).toHaveBeenCalledTimes(1);
  });

  it('isolates native session and CSRF cookies by book, path, and browser name', async () => {
    const upstream = new Headers({ 'content-type': 'text/html' });
    upstream.append(
      'set-cookie',
      'nexg_accounting_session=abc; Expires=Tue, 01 Dec 2026 10:00:00 GMT; Max-Age=3600; Domain=booking.nexgapp.com; Path=/',
    );
    upstream.append('set-cookie', 'XSRF-TOKEN=token%3D%3D; Path=/');
    upstream.append('set-cookie', 'unrelated=99; Domain=control.nexgapp.com');
    for (const [book, path, alias] of [
      ['books', mount, 'nexg_aureus'],
      ['example', demo, 'nexg_aureus_demo'],
    ] as const) {
      const req = new Request(admin + path + '/admin/accounting/overview', {
        headers: { cookie: 'nexg_aureus_session=live; nexg_aureus_demo_session=example' },
      });
      const result = await proxyAccounting(
        req,
        book,
        ['admin', 'accounting', 'overview'],
        session,
        async (target, init) => {
          expect(String(target)).toContain(
            book === 'books' ? '/aureus-accounting/' : '/aureus-accounting-demo/',
          );
          expect(new Headers(init?.headers).get('cookie')).toBe(
            'nexg_accounting_session=' + (book === 'books' ? 'live' : 'example'),
          );
          return new Response('<body class="fi-body">Aureus</body>', { headers: upstream });
        },
      );
      const values = result.headers.getSetCookie();
      expect(values).toHaveLength(2);
      expect(values[0]).toContain(
        alias + '_session=abc; Path=' + path + '; Secure; SameSite=Strict; HttpOnly',
      );
      expect(values[0]).toContain('Expires=Tue, 01 Dec 2026 10:00:00 GMT');
      expect(values[1]).toBe(
        alias + '_xsrf=token%3D%3D; Path=' + path + '; Secure; SameSite=Strict',
      );
      expect(values.join(';')).not.toContain('Domain=');
    }
  });

  it('serves Filament pages, assets and binary downloads with their respective response policies', async () => {
    const req = new Request(admin + mount);
    const html = () =>
      new Response('<body class="fi-body">', {
        headers: { 'content-type': 'text/html; charset=UTF-8' },
      });
    const page = await proxyAccounting(
      req,
      'books',
      ['admin', 'accounting', 'overview'],
      session,
      async () => html(),
    );
    expect(page.headers.get('content-security-policy')).toContain(
      "script-src 'self' 'unsafe-inline' 'unsafe-eval'",
    );
    expect(page.headers.get('x-frame-options')).toBe('SAMEORIGIN');
    const preview = await proxyAccounting(
      req,
      'books',
      ['storage', 'document'],
      session,
      async () => html(),
    );
    expect(preview.headers.get('content-security-policy')).toContain('sandbox');
    const bytes = new Uint8Array([0, 127, 254]);
    const download = await proxyAccounting(
      req,
      'books',
      ['admin', 'accounting', 'export'],
      session,
      async () =>
        new Response(bytes, {
          headers: {
            'content-disposition': 'attachment; filename=report.pdf',
            'content-type': 'application/pdf',
          },
        }),
    );
    expect(download.headers.get('content-disposition')).toContain('report.pdf');
    expect(new Uint8Array(await download.arrayBuffer())).toEqual(bytes);
  });

  it('permits in-scope redirects and preserves signed query parameters', async () => {
    const req = new Request(admin + demo);
    for (const location of [
      'https://booking.nexgapp.com/aureus-accounting-demo/admin/accounting/order-settlements?signature=first%2Bval',
      'https://control.nexgapp.com' +
        demo +
        '/admin/accounting/order-settlements?signature=first%2Bval',
    ]) {
      const result = await proxyAccounting(req, 'example', [], session, async () =>
        Response.redirect(location, 302),
      );
      expect(result.status).toBe(302);
      expect(result.headers.get('location')).toBe(
        demo + '/admin/accounting/order-settlements?signature=first%2Bval',
      );
    }
    for (const location of [
      'https://other.example/',
      'https://control.nexgapp.com' + mount + '/admin/accounting/overview',
    ]) {
      expect(
        (
          await proxyAccounting(req, 'example', [], session, async () =>
            Response.redirect(location, 302),
          )
        ).status,
      ).toBe(502);
    }
    const send = vi.fn<typeof fetch>();
    expect((await proxyAccounting(req, 'books', ['..'], session, send)).status).toBe(400);
    expect(send).not.toHaveBeenCalled();
  });

  it('checks Origin on all Livewire operations and denies uploads for view grants', async () => {
    const update = ['livewire-a1b2c3d4', 'update'];
    const send = vi.fn<typeof fetch>(async () => Response.json({ components: [] }));
    const req = (headers: Record<string, string>) =>
      new Request('http://localhost:3000' + mount + '/livewire-a1b2c3d4/update', {
        method: 'POST',
        headers,
        body: '{}',
      });
    expect(
      (
        await proxyAccounting(
          req({ host: 'portal.example', origin: 'https://portal.example' }),
          'books',
          update,
          viewer,
          send,
        )
      ).status,
    ).toBe(200);
    for (const headers of [
      { host: 'portal.example' },
      { host: 'portal.example', origin: 'http://portal.example' },
      {
        host: 'portal.example',
        origin: 'https://other.example',
        'x-forwarded-host': 'other.example',
      },
    ]) {
      expect(
        (
          await proxyAccounting(
            req(headers as Record<string, string>),
            'books',
            update,
            session,
            send,
          )
        ).status,
      ).toBe(403);
    }
    expect(
      (
        await proxyAccounting(
          post(mount),
          'books',
          ['livewire-a1b2c3d4', 'upload-file'],
          viewer,
          send,
        )
      ).status,
    ).toBe(403);
    expect(
      (await proxyAccounting(post(mount), 'books', ['admin', 'accounting', 'save'], viewer, send))
        .status,
    ).toBe(403);
    expect(send).toHaveBeenCalledTimes(1);
  });

  it('retains multipart upload boundaries and native file bytes for Finance full', async () => {
    const form = new FormData();
    form.set('file', new Blob(['invoice-content'], { type: 'text/plain' }), 'invoice.txt');
    const req = new Request(admin + mount + '/livewire-a1b2c3d4/upload-file?signature=x', {
      method: 'POST',
      headers: { origin: admin },
      body: form,
    });
    const result = await proxyAccounting(
      req,
      'books',
      ['livewire-a1b2c3d4', 'upload-file'],
      session,
      async (url, init) => {
        expect(String(url)).toContain('?signature=x');
        const incoming = new Response(init?.body, { headers: init?.headers });
        const upload = (await incoming.formData()).get('file') as File;
        expect(await upload.text()).toBe('invoice-content');
        return Response.json({ paths: ['fixture'] });
      },
    );
    expect(await result.json()).toEqual({ paths: ['fixture'] });
  });
});
