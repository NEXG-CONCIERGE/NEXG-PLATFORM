import { beforeEach, describe, expect, it, vi } from 'vitest';
import type * as AccountingProxy from './accounting-proxy';

const { createClient, proxyAccounting } = vi.hoisted(() => ({
  createClient: vi.fn(),
  proxyAccounting: vi.fn(),
}));

vi.mock('server-only', () => ({}));
vi.mock('@/lib/supabase/server', () => ({ createClient }));
vi.mock('./accounting-proxy', async (importOriginal) => ({
  ...(await importOriginal<typeof AccountingProxy>()),
  proxyAccounting,
}));

import { accountingHandler } from './accounting-handler';
import { ACCOUNTING_SESSION_WINDOW_MS, forgetAccountingSessions } from './accounting-session';

const incoming = () => new Request('https://admin.example/accounting/workspace');
const token = 'header.' + btoa(JSON.stringify({ sub: 'staff-login' })) + '.signature';

function staffFixture({
  userId = 'staff-login',
  status = 'active',
  city = null,
  level = 'view',
  oneCall = true,
}: {
  userId?: string;
  status?: string;
  city?: string | null;
  level?: string;
  /** False: the database has no rpc_my_staff_session yet, so the five reads run. */
  oneCall?: boolean;
} = {}) {
  const calls: string[] = [];
  const data: Record<string, unknown> = {
    staff_user: { id: 'staff-record', status },
    role_grant: [{ city_id: city, expires_at: null, role: { key: 'finance' } }],
    role_module_access: [{ role_key: 'finance', module_key: 'finance', level }],
  };
  createClient.mockReturnValue({
    auth: {
      getSession: async () => ({ data: { session: { access_token: token } } }),
      getUser: async () => {
        calls.push('verify-user');
        return { data: { user: { id: userId } } };
      },
    },
    /* Like supabase-js's query builder: a thenable with no .catch. */
    rpc: vi.fn((name: string, args?: { p_accounting_only?: boolean }) => {
      if (name !== 'rpc_my_staff_session')
        throw new Error('Accounting should not fetch avatar data');
      calls.push(`rpc_my_staff_session:${String(args?.p_accounting_only)}`);
      const answer = oneCall
        ? {
            data: {
              staff: data.staff_user,
              avatar_path: null,
              grants: data.role_grant,
              modules: null,
              access: data.role_module_access,
            },
            error: null,
          }
        : { data: null, error: { code: 'PGRST202' } };
      return {
        then: (
          resolve: (result: typeof answer) => unknown,
          reject?: (thrown: unknown) => unknown,
        ) => Promise.resolve(answer).then(resolve, reject),
      };
    }),
    from(table: string) {
      calls.push(table);
      const query = {
        select: () => query,
        eq: (field: string, value: string) => {
          if (table === 'role_module_access') calls.push(field + ':' + value);
          return query;
        },
        is: () => query,
        maybeSingle: () => query,
        then: (resolve: (result: { data: unknown }) => void) => resolve({ data: data[table] }),
      };
      return query;
    },
  });
  return calls;
}

describe('Accounting workspace requests', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.useRealTimers();
    forgetAccountingSessions();
    proxyAccounting.mockResolvedValue(new Response('native accounting'));
  });

  it('uses the verified Finance grant without loading console presentation data', async () => {
    const calls = staffFixture();
    const request = incoming();
    const response = await accountingHandler('books')(request, { params: {} });
    expect(await response.text()).toBe('native accounting');
    expect(proxyAccounting).toHaveBeenCalledWith(request, 'books', [], { token, access: 'view' });
    expect(calls.sort()).toEqual(['rpc_my_staff_session:true', 'verify-user']);
  });

  it('falls back to the five reads while the database has no rpc_my_staff_session', async () => {
    const calls = staffFixture({ oneCall: false });
    const request = incoming();
    const response = await accountingHandler('books')(request, { params: {} });
    expect(await response.text()).toBe('native accounting');
    expect(proxyAccounting).toHaveBeenCalledWith(request, 'books', [], { token, access: 'view' });
    expect(calls.sort()).toEqual([
      'module_key:finance',
      'role_grant',
      'role_module_access',
      'rpc_my_staff_session:true',
      'staff_user',
      'verify-user',
    ]);
  });

  it.each([
    [{ city: 'Nairobi' }, 403],
    [{ status: 'suspended' }, 403],
    [{ userId: 'different-login' }, 401],
    [{ city: 'Nairobi', oneCall: false }, 403],
    [{ status: 'suspended', oneCall: false }, 403],
    [{ userId: 'different-login', oneCall: false }, 401],
  ] as const)('still refuses %j before proxying', async (fixture, expectedStatus) => {
    staffFixture(fixture);
    const response = await accountingHandler('books')(incoming(), { params: {} });
    expect(response.status).toBe(expectedStatus);
    expect(proxyAccounting).not.toHaveBeenCalled();
  });

  /*
   * One Accounting screen loads about 30 files and calls through this route.
   * Each used to ask Supabase twice; together they filled the API's ten
   * database connections (live logs, 1 Dec 2026).
   */
  it('checks the staff session once for a screenful of requests', async () => {
    const calls = staffFixture();
    const responses = await Promise.all(
      Array.from({ length: 30 }, () => accountingHandler('books')(incoming(), { params: {} })),
    );
    expect(responses.every((response) => response.status === 200)).toBe(true);
    expect(proxyAccounting).toHaveBeenCalledTimes(30);
    expect(calls.sort()).toEqual(['rpc_my_staff_session:true', 'verify-user']);

    /* A later request inside the window reuses the answer too. */
    await accountingHandler('books')(incoming(), { params: {} });
    expect(calls).toHaveLength(2);
  });

  it('checks again once the window has passed', async () => {
    vi.useFakeTimers();
    const calls = staffFixture();
    await accountingHandler('books')(incoming(), { params: {} });
    vi.advanceTimersByTime(ACCOUNTING_SESSION_WINDOW_MS - 1);
    await accountingHandler('books')(incoming(), { params: {} });
    expect(calls).toHaveLength(2);

    vi.advanceTimersByTime(2);
    await accountingHandler('books')(incoming(), { params: {} });
    expect(calls.sort()).toEqual([
      'rpc_my_staff_session:true',
      'rpc_my_staff_session:true',
      'verify-user',
      'verify-user',
    ]);
  });

  it('never remembers a refusal, and stops at once when access is removed', async () => {
    const refused = staffFixture({ status: 'suspended' });
    expect((await accountingHandler('books')(incoming(), { params: {} })).status).toBe(403);
    expect((await accountingHandler('books')(incoming(), { params: {} })).status).toBe(403);
    /* Both refusals asked: a refusal is not kept. */
    expect(refused.filter((call) => call === 'verify-user')).toHaveLength(2);
    expect(proxyAccounting).not.toHaveBeenCalled();

    /* Access restored: the very next request is let through. */
    staffFixture();
    expect((await accountingHandler('books')(incoming(), { params: {} })).status).toBe(200);
  });

  it('refuses a signed-out browser without asking anyone', async () => {
    const calls = staffFixture();
    await accountingHandler('books')(incoming(), { params: {} });
    createClient.mockReturnValue({
      auth: { getSession: async () => ({ data: { session: null } }) },
    });
    const response = await accountingHandler('books')(incoming(), { params: {} });
    expect(response.status).toBe(401);
    expect(calls).toHaveLength(2);
    expect(proxyAccounting).toHaveBeenCalledTimes(1);
  });

  it('checks a new sign-in afresh', async () => {
    const calls = staffFixture();
    await accountingHandler('books')(incoming(), { params: {} });
    const other = 'header.' + btoa(JSON.stringify({ sub: 'staff-login', n: 2 })) + '.signature';
    const client = createClient() as { auth: { getSession: unknown } };
    client.auth.getSession = async () => ({ data: { session: { access_token: other } } });
    createClient.mockReturnValue(client);
    await accountingHandler('books')(incoming(), { params: {} });
    expect(calls.filter((call) => call === 'verify-user')).toHaveLength(2);
    expect(proxyAccounting).toHaveBeenLastCalledWith(expect.anything(), 'books', [], {
      token: other,
      access: 'view',
    });
  });
});
