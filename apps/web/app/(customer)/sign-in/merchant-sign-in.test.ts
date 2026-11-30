import { beforeEach, describe, expect, it, vi } from 'vitest';

import { finishEmailCodeSignIn, finishMerchantEmailSignIn, signIn } from './actions';

const mock = vi.hoisted(() => ({
  rpc: vi.fn(),
  getUser: vi.fn(),
  signInWithPassword: vi.fn(),
  redirect: vi.fn(),
}));

vi.mock('next/navigation', () => ({ redirect: mock.redirect }));
vi.mock('@/lib/supabase/server', () => ({
  createClient: () => ({ auth: mock, rpc: mock.rpc }),
}));

function form() {
  const data = new FormData();
  data.set('portal', 'merchant');
  data.set('email', 'owner@example.test');
  data.set('password', 'fixture password');
  data.set('next', '/merchant/menu');
  return data;
}

describe('returning merchant sign-in', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mock.getUser.mockResolvedValue({
      data: { user: { id: 'owner', is_anonymous: false, email_confirmed_at: 'verified' } },
      error: null,
    });
    mock.signInWithPassword.mockResolvedValue({ error: null });
    mock.rpc.mockImplementation(async (fn: string) =>
      fn === 'fn_partner_home'
        ? { data: { kind: 'merchant', home: '/merchant' }, error: null }
        : { data: { joined: [] }, error: null },
    );
  });

  it('opens the saved workspace for password sign-in and preserves a workspace bookmark', async () => {
    expect(await signIn(form())).toMatchObject({ ok: true, redirectTo: '/merchant/menu' });
    expect(mock.rpc.mock.calls).toEqual([['rpc_merchant_invites_accept'], ['fn_partner_home']]);
  });

  it('accepts existing invites before routing a verified email-code account', async () => {
    expect(await finishMerchantEmailSignIn()).toMatchObject({ ok: true, redirectTo: '/merchant' });
    expect(mock.rpc.mock.calls).toEqual([['rpc_merchant_invites_accept'], ['fn_partner_home']]);
  });

  it('keeps a failed workspace read out of registration for either method', async () => {
    mock.rpc.mockResolvedValue({ data: null, error: { message: 'temporary error' } });
    for (const result of [await signIn(form()), await finishMerchantEmailSignIn()]) {
      expect(result).toMatchObject({
        ok: false,
        message: expect.stringContaining('saved workspace'),
      });
      expect(result).not.toHaveProperty('redirectTo');
    }
    expect(mock.redirect).not.toHaveBeenCalled();
  });

  it('does not attach a workspace to a different account', async () => {
    mock.rpc.mockResolvedValue({ data: { kind: 'guest', home: '/' }, error: null });
    expect(await signIn(form())).toMatchObject({
      ok: false,
      message: expect.stringContaining('no merchant workspace'),
    });
  });

  it('does not accept invitations for an anonymous or unconfirmed code session', async () => {
    mock.getUser.mockResolvedValue({ data: { user: { id: 'anonymous', is_anonymous: true } } });
    expect(await finishMerchantEmailSignIn()).toMatchObject({ ok: false });
    expect(mock.rpc).not.toHaveBeenCalled();
  });
});

describe('email-code sign-in on the other portals', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mock.getUser.mockResolvedValue({
      data: { user: { id: 'rider', is_anonymous: false, email_confirmed_at: 'verified' } },
      error: null,
    });
  });

  it('takes a rider with no password to the rider dashboard', async () => {
    mock.rpc.mockImplementation(async (fn: string) =>
      fn === 'fn_partner_home'
        ? { data: { kind: 'rider', home: '/rider' }, error: null }
        : { data: { joined: [] }, error: null },
    );
    expect(await finishEmailCodeSignIn('rider', '/rider/jobs')).toMatchObject({
      ok: true,
      redirectTo: '/rider/jobs',
    });
  });

  it('sends a host who used the customer page to the host workspace', async () => {
    mock.rpc.mockImplementation(async (fn: string) =>
      fn === 'fn_partner_home'
        ? { data: { kind: 'host', home: '/host' }, error: null }
        : { data: { joined: [] }, error: null },
    );
    expect(await finishEmailCodeSignIn('customer')).toMatchObject({
      ok: true,
      redirectTo: '/host',
    });
  });

  it('ignores a next address that leaves the site', async () => {
    mock.rpc.mockResolvedValue({ data: null, error: null });
    const result = await finishEmailCodeSignIn('customer', '//evil.example');
    expect(result.ok).toBe(true);
    expect(result.redirectTo).not.toContain('evil');
  });

  it('refuses a session that is still anonymous', async () => {
    mock.getUser.mockResolvedValue({ data: { user: { id: 'a', is_anonymous: true } } });
    expect(await finishEmailCodeSignIn('rider')).toMatchObject({ ok: false });
  });
});
