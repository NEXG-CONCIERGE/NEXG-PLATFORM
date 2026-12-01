import 'server-only';

import type { AccountingAccess } from './accounting-access';
import { readAccountingStaffSession } from './staff';
import { createClient } from './supabase/server';

/**
 * The staff check for the Accounting workspace, made once per short window
 * instead of once per file.
 *
 * Every script, stylesheet, image and Livewire call of the embedded workspace
 * comes through the proxy route. Each used to ask Supabase twice (is this
 * session real, and is this person Finance staff), so one Accounting screen
 * made about 30 checks inside 300 ms and repeated them every few seconds
 * (live logs, 1 Dec 2026). That alone could fill the API's ten database
 * connections.
 *
 * What is kept: an answer that allowed access, for the access token it was
 * given for, for at most a minute and never past the token's own expiry.
 * What is never kept: a refusal or a failed check, so regaining access shows
 * at once and an outage is not remembered as "no".
 *
 * What this does not relax:
 *  - a signed-out browser has no token, so it is refused without a lookup;
 *  - a new sign-in or a refreshed token is a different token, checked afresh;
 *  - the middleware's idle rule still closes a quiet session on every request;
 *  - the accounting service checks the same token itself on every call.
 * The one thing that changes is that someone whose Finance access is removed
 * keeps the workspace for up to a minute, not zero seconds.
 */
export const ACCOUNTING_SESSION_WINDOW_MS = 60_000;

/** Enough for every finance user at once; old entries are dropped first. */
const MOST_REMEMBERED = 200;

export type AccountingSession =
  | { status: 200; accessToken: string; access: AccountingAccess | null }
  | { status: 401 | 403 };

interface Remembered {
  until: number;
  answer: Promise<AccountingSession>;
}

const remembered = new Map<string, Remembered>();

/** When the token itself stops being valid, in milliseconds, if it says. */
function tokenExpiry(token: string): number | null {
  const payload = token.split('.')[1];
  if (!payload) return null;
  try {
    const base64 = payload.replace(/-/g, '+').replace(/_/g, '/');
    const claims = JSON.parse(atob(base64.padEnd(Math.ceil(base64.length / 4) * 4, '='))) as {
      exp?: unknown;
    };
    return typeof claims.exp === 'number' && Number.isFinite(claims.exp) ? claims.exp * 1000 : null;
  } catch {
    return null;
  }
}

function forget(token: string, entry: Remembered) {
  if (remembered.get(token) === entry) remembered.delete(token);
}

export async function accountingSession(now: () => number = Date.now): Promise<AccountingSession> {
  const {
    data: { session },
  } = await createClient().auth.getSession();
  const token = session?.access_token;
  if (!token) return { status: 401 };

  const started = now();
  const hit = remembered.get(token);
  if (hit && hit.until > started) return hit.answer;

  const expiry = tokenExpiry(token);
  const entry: Remembered = {
    until: Math.min(started + ACCOUNTING_SESSION_WINDOW_MS, expiry ?? Number.POSITIVE_INFINITY),
    /* Requests that arrive while the check is in flight share it. */
    answer: readAccountingStaffSession().then(
      (answer) => {
        /* Only "yes, for this very token" is worth remembering. */
        if (answer.status !== 200 || !answer.access || answer.accessToken !== token) {
          forget(token, entry);
        }
        return answer;
      },
      (thrown: unknown) => {
        forget(token, entry);
        throw thrown;
      },
    ),
  };
  remembered.set(token, entry);

  if (remembered.size > MOST_REMEMBERED) {
    for (const [key, value] of remembered) {
      if (value.until <= started) remembered.delete(key);
    }
    /* Still too many: a Map lists its oldest entries first. */
    for (const key of remembered.keys()) {
      if (remembered.size <= MOST_REMEMBERED) break;
      remembered.delete(key);
    }
  }
  return entry.answer;
}

/** For tests: start with nothing remembered. */
export function forgetAccountingSessions() {
  remembered.clear();
}
