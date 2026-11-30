import 'server-only';

import type { AccountingBook } from './accounting-mounts';
import { accountingProblem, proxyAccounting } from './accounting-proxy';
import { readStaffSession } from './staff';

export function accountingHandler(book: AccountingBook) {
  return async (request: Request, { params }: { params: { path?: string[] } }) => {
    try {
      const session = await readStaffSession();
      if (session.status === 401)
        return accountingProblem(401, 'Sign in to Admin to open Accounting.');
      if (session.status !== 200 || !session.staff.accountingAccess) {
        return accountingProblem(403, 'Company-wide Finance access is required.');
      }
      return await proxyAccounting(request, book, params.path ?? [], {
        token: session.accessToken,
        access: session.staff.accountingAccess,
      });
    } catch {
      return accountingProblem(503, 'Staff access could not be verified. Try again.');
    }
  };
}
