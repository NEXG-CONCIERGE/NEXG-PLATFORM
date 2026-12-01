import { unstable_cache } from 'next/cache';
import { redirect } from 'next/navigation';
import * as React from 'react';

import { createClient } from '@/lib/supabase/server';
import { accountingAccessFor, type AccountingAccess } from '@/lib/accounting-access';

export type AccessLevel =
  | 'full'
  | 'view'
  | 'own_city'
  | 'limited'
  | 'view_invoices'
  | 'own_actions'
  | 'none';

export interface ConsoleModule {
  key: string;
  label: string;
  section: string;
  href: string | null;
  sort: number;
  /** A lucide name; the shell maps it to a component. */
  icon: string | null;
  level: AccessLevel;
  note: string | null;
}

export interface StaffContext {
  accountingAccess: AccountingAccess | null;
  staffId: string;
  displayName: string;
  email: string;
  /** Short-lived signed URL for the profile photo, if they have one. */
  avatarUrl: string | null;
  /** Role keys granted to this account, across all cities. */
  roles: string[];
  isSuperAdmin: boolean;
  /** Null city on any grant means every city. */
  allCities: boolean;
  cities: string[];
  /** The modules this person may reach, best level first where roles overlap. */
  modules: ConsoleModule[];
}

/** Which level wins when someone holds two roles that both reach a module. */
const STRENGTH: Record<AccessLevel, number> = {
  full: 6,
  own_city: 5,
  limited: 4,
  view_invoices: 3,
  view: 2,
  own_actions: 1,
  none: 0,
};

/**
 * The signed-in staff member, or a redirect to sign-in.
 *
 * Being signed in is not the same as being staff: an applicant holds an
 * anonymous session against the same Supabase project. What makes someone
 * staff is a row in staff_user, and what they may do comes from role_grant —
 * both of which RLS enforces on every query regardless of what this returns.
 * This exists so the console can render the right chrome, not to grant
 * anything.
 *
 * The module list is the same one the permission matrix draws, so the
 * sidebar a person sees and the row the matrix shows for their role cannot
 * disagree.
 */
/* React.cache exists in the React build Next ships for the app router;
   the plain build tests run on lacks it, and there one call per page is fine. */
const cache: <T extends (...args: never[]) => unknown>(fn: T) => T =
  (React as { cache?: <T>(fn: T) => T }).cache ?? ((fn) => fn);

type StaffSession =
  | { status: 200; staff: StaffContext; accessToken: string }
  | { status: 401 | 403 };

export const readStaffSession = cache(loadStaffSession);

export async function readAccountingStaffSession() {
  const session = await readStaffSession(true);
  if (session.status !== 200) return session;
  return {
    status: 200 as const,
    accessToken: session.accessToken,
    access: session.staff.accountingAccess,
  };
}

export const requireStaff = cache(async () => {
  const result = await readStaffSession();
  if (result.status !== 200) redirect(result.status === 401 ? '/sign-in' : '/sign-in?denied=1');
  return result.staff;
});

/** The user id inside the access token, read without a network call (and
    without touching session.user, which logs a warning on the server). */
function subjectOf(token: string | undefined): string | null {
  const payload = token?.split('.')[1];
  if (!payload) return null;
  try {
    const base64 = payload.replace(/-/g, '+').replace(/_/g, '/');
    const claims = JSON.parse(atob(base64.padEnd(Math.ceil(base64.length / 4) * 4, '='))) as {
      sub?: unknown;
    };
    return typeof claims.sub === 'string' ? claims.sub : null;
  } catch {
    return null;
  }
}

type Client = ReturnType<typeof createClient>;

/** What the console needs about the signed-in person, before any page data. */
interface StaffParts {
  staff: { id: string; display_name: string | null; email: string; status: string } | null;
  grants: {
    city_id: string | null;
    expires_at: string | null;
    city: { name: string } | null;
    role: { key: string } | null;
  }[];
  avatarPath: string | null;
  modules:
    | {
        key: string;
        label: string;
        section: string;
        href: string | null;
        sort: number;
        icon: string | null;
      }[]
    | null;
  access: { role_key: string; module_key: string; level: AccessLevel; note: string | null }[];
}

/*
 * One request (rpc_my_staff_session, 30 Nov 2026) instead of the five reads
 * in readStaffPartsOneByOne, so every console page waits for two requests
 * (this and the sign-in check) instead of six. The function runs as the
 * caller, so row security sees exactly what the five reads saw.
 *
 * Until migration 20270366000200 is on the database the call fails, and the
 * five reads run as before; that keeps the console working whichever of the
 * deploy and the database push lands first. Remove the fallback once the
 * migration is live everywhere.
 */
async function readStaffParts(
  supabase: Client,
  userId: string,
  accountingOnly: boolean,
): Promise<StaffParts> {
  type Answer = {
    data: (Omit<StaffParts, 'avatarPath'> & { avatar_path: string | null }) | null;
    error: unknown;
  };
  /* A refusal and a thrown error both mean the five reads. The query builder
     is a thenable with no .catch, so it is awaited inside try. */
  let answer: Answer;
  try {
    answer = (await supabase.rpc(
      'rpc_my_staff_session' as never,
      { p_accounting_only: accountingOnly } as never,
    )) as unknown as Answer;
  } catch (thrown: unknown) {
    answer = { data: null, error: thrown };
  }
  const { data, error } = answer;
  if (!error && data) {
    return {
      staff: data.staff,
      grants: data.grants ?? [],
      avatarPath: data.avatar_path,
      modules: data.modules,
      access: data.access ?? [],
    };
  }
  return readStaffPartsOneByOne(supabase, userId, accountingOnly);
}

async function readStaffPartsOneByOne(
  supabase: Client,
  userId: string,
  accountingOnly: boolean,
): Promise<StaffParts> {
  const accessQuery = supabase
    .from('role_module_access')
    .select('role_key, module_key, level, note');
  const [staffRes, grantsRes, mine, modules, accessRes] = await Promise.all([
    supabase
      .from('staff_user')
      .select('id, display_name, email, status')
      .eq('user_id', userId)
      .maybeSingle(),
    supabase
      .from('role_grant')
      .select(
        'city_id, expires_at, city(name), role(key), staff_user!role_grant_staff_user_id_fkey!inner(user_id)',
      )
      .eq('staff_user.user_id', userId)
      .is('revoked_at', null),
    /* The column is newer than the generated types, hence the loose read. */
    accountingOnly
      ? null
      : (
          supabase.rpc('rpc_my_staff_profile' as never) as unknown as Promise<{
            data: { avatar_path?: string | null } | null;
          }>
        ).then(({ data }) => data),
    accountingOnly
      ? null
      : supabase
          .from('console_module')
          .select('key, label, section, href, sort, icon')
          .order('sort')
          .then(({ data }) => data),
    accountingOnly ? accessQuery.eq('module_key', 'finance') : accessQuery,
  ]);
  return {
    staff: staffRes.data,
    grants: (grantsRes.data ?? []) as StaffParts['grants'],
    avatarPath: mine?.avatar_path ?? null,
    modules: modules as StaffParts['modules'],
    access: (accessRes.data ?? []) as StaffParts['access'],
  };
}

/*
 * A signed link lasts an hour; reuse it for 50 minutes instead of asking
 * Storage on every page (up to 0.3 s on the slowest path of every console
 * page). The path is the person's own file, so the key cannot hand one
 * person's photo to another. A new photo has a new path.
 */
function signedAvatarUrl(supabase: Client, path: string): Promise<string | null> {
  return unstable_cache(
    async () => {
      const { data: signed } = await supabase.storage
        .from('staff-avatars')
        .createSignedUrl(path, 3600);
      // A failed signing throws, so it is not cached as "no photo".
      if (!signed?.signedUrl) throw new Error('Avatar link not signed.');
      return signed.signedUrl;
    },
    ['staff-avatar-url', path],
    { revalidate: 3000 },
  )().catch(() => null);
}

/*
 * Every console page opens with this, so its round trips are the floor
 * under every page's load time: the sign-in check and the staff set-up run
 * side by side, and the page asks for its own data after both.
 *
 * The id comes from the session cookie, which costs nothing to read. That
 * is safe to lean on because getUser() still checks the session with
 * Supabase in the same batch and the page stops if it fails, and because
 * every query is made with that same token, so RLS refuses a forged one.
 * cache() makes a page that calls this twice pay for it once.
 */
async function loadStaffSession(accountingOnly = false): Promise<StaffSession> {
  const supabase = createClient();

  const {
    data: { session },
  } = await supabase.auth.getSession();
  const userId = subjectOf(session?.access_token);
  if (!session || !userId) return { status: 401 };

  const [checked, parts] = await Promise.all([
    supabase.auth.getUser(),
    readStaffParts(supabase, userId, accountingOnly),
  ]);

  const user = checked.data.user;
  if (!user || user.id !== userId) return { status: 401 };

  const staff = parts.staff;
  if (!staff || staff.status !== 'active') return { status: 403 };

  /* A photo is optional and never worth failing a page over. */
  const avatarUrl =
    accountingOnly || !parts.avatarPath ? null : await signedAvatarUrl(supabase, parts.avatarPath);

  const rows = parts.grants;
  const roles = rows.flatMap((g) => {
    const role = g.role as { key: string } | null;
    return role ? [role.key] : [];
  });

  const allCities = rows.some((g) => g.city_id === null);
  const cities = [
    ...new Set(
      rows.flatMap((g) => {
        const city = g.city as { name: string } | null;
        return city ? [city.name] : [];
      }),
    ),
  ].sort();

  /* Modules, merged across every role held. */
  const access = parts.access.filter((a) => roles.includes(a.role_key));

  const best = new Map<string, { level: AccessLevel; note: string | null }>();
  for (const a of (access ?? []) as {
    module_key: string;
    level: AccessLevel;
    note: string | null;
  }[]) {
    const current = best.get(a.module_key);
    if (!current || STRENGTH[a.level] > STRENGTH[current.level]) {
      best.set(a.module_key, { level: a.level, note: a.note });
    }
  }

  const reachable: ConsoleModule[] = (
    (parts.modules ?? []) as {
      key: string;
      label: string;
      section: string;
      href: string | null;
      sort: number;
      icon: string | null;
    }[]
  )
    .map((m) => ({
      ...m,
      level: best.get(m.key)?.level ?? ('none' as AccessLevel),
      note: best.get(m.key)?.note ?? null,
    }))
    .filter((m) => m.level !== 'none');

  const context: StaffContext = {
    accountingAccess: accountingAccessFor(rows, access),
    staffId: staff.id,
    displayName: staff.display_name ?? staff.email,
    email: staff.email,
    avatarUrl,
    roles,
    /*
     * This read `roles.includes('ops_manager')`, which is a different role.
     * It only drove a label, so nothing was granted wrongly — but anything
     * that later gated on it would have handed every ops manager the
     * console's most privileged chrome.
     */
    isSuperAdmin: roles.includes('super_admin'),
    allCities,
    cities,
    modules: reachable,
  };
  return { status: 200, staff: context, accessToken: session.access_token };
}

/**
 * Refuses a page the signed-in person's roles do not reach.
 *
 * The sidebar already leaves those modules out, so arriving here means a
 * typed URL or a stale link. It redirects rather than throwing, because a
 * stack trace tells someone probing the console more than a redirect does.
 */
export function requireModule(staff: StaffContext, moduleKey: string): ConsoleModule {
  const found = staff.modules.find((m) => m.key === moduleKey);
  if (!found) redirect('/?denied=' + encodeURIComponent(moduleKey));
  return found;
}
