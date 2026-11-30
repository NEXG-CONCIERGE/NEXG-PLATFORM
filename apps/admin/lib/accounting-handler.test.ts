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

const incoming = () => new Request('https://admin.example/accounting/workspace');
const token = 'header.' + btoa(JSON.stringify({ sub: 'staff-login' })) + '.signature';

function staffFixture({
  userId = 'staff-login',
  status = 'active',
  city = null,
  level = 'view',
}: { userId?: string; status?: string; city?: string | null; level?: string } = {}) {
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
    rpc: vi.fn(() => {
      throw new Error('Accounting should not fetch avatar data');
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
    proxyAccounting.mockResolvedValue(new Response('native accounting'));
  });

  it('uses the verified Finance grant without loading console presentation data', async () => {
    const calls = staffFixture();
    const request = incoming();
    const response = await accountingHandler('books')(request, { params: {} });
    expect(await response.text()).toBe('native accounting');
    expect(proxyAccounting).toHaveBeenCalledWith(request, 'books', [], { token, access: 'view' });
    expect(calls.sort()).toEqual([
      'module_key:finance',
      'role_grant',
      'role_module_access',
      'staff_user',
      'verify-user',
    ]);
  });

  it.each([
    [{ city: 'Nairobi' }, 403],
    [{ status: 'suspended' }, 403],
    [{ userId: 'different-login' }, 401],
  ] as const)('still refuses %j before proxying', async (fixture, expectedStatus) => {
    staffFixture(fixture);
    const response = await accountingHandler('books')(incoming(), { params: {} });
    expect(response.status).toBe(expectedStatus);
    expect(proxyAccounting).not.toHaveBeenCalled();
  });
});
