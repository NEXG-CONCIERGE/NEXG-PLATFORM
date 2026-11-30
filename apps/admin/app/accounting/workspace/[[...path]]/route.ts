import 'server-only';

import { accountingProblem, proxyAccounting } from '@/lib/accounting-proxy';
import { readStaffSession } from '@/lib/staff';

export const runtime = 'nodejs';
export const dynamic = 'force-dynamic';
export const maxDuration = 40;

async function handle(request: Request, { params }: { params: { path?: string[] } }) {
  try {
    const session = await readStaffSession();
    if (session.status === 401)
      return accountingProblem(401, 'Sign in to Admin to open Accounting.');
    if (session.status !== 200 || !session.staff.accountingAccess) {
      return accountingProblem(403, 'Company-wide Finance access is required.');
    }
    return await proxyAccounting(request, params.path ?? [], {
      token: session.accessToken,
      access: session.staff.accountingAccess,
    });
  } catch {
    return accountingProblem(503, 'Staff access could not be verified. Try again.');
  }
}

export {
  handle as GET,
  handle as HEAD,
  handle as POST,
  handle as PUT,
  handle as PATCH,
  handle as DELETE,
};
