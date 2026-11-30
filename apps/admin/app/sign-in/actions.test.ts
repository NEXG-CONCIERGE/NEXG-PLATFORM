import { beforeEach, describe, expect, it, vi } from 'vitest';

import { signIn } from './actions';

const mock = vi.hoisted(() => ({
  signInWithPassword: vi.fn(),
  rpc: vi.fn(),
  redirect: vi.fn(),
}));

vi.mock('next/headers', () => ({ headers: () => new Headers() }));
vi.mock('next/navigation', () => ({ redirect: mock.redirect }));
vi.mock('@/lib/supabase/server', () => ({
  createClient: () => ({ auth: { signInWithPassword: mock.signInWithPassword }, rpc: mock.rpc }),
}));

function form() {
  const data = new FormData();
  data.set('email', 'staff@example.test');
  data.set('password', 'fixture password');
  return data;
}

describe('Admin sign-in', () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it.each([
    [{ status: 503 }, 'Staff sign-in is temporarily unavailable.'],
    [{ name: 'AuthRetryableFetchError', status: 0 }, 'Staff sign-in is temporarily unavailable.'],
    [{ status: 429 }, 'Too many sign-in attempts.'],
  ])('does not report transient failures as a bad password (%s)', async (error, message) => {
    mock.signInWithPassword.mockResolvedValue({ error });
    expect(await signIn(null, form())).toMatchObject({
      ok: false,
      message: expect.stringContaining(message),
    });
    expect(mock.rpc).not.toHaveBeenCalled();
    expect(mock.redirect).not.toHaveBeenCalled();
  });

  it('does not distinguish an unknown account from wrong credentials', async () => {
    mock.signInWithPassword.mockResolvedValue({
      error: { code: 'invalid_credentials', status: 400 },
    });
    expect(await signIn(null, form())).toEqual({
      ok: false,
      message: 'That email and password do not match.',
    });
  });
});
