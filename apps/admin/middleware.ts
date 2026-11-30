import { createServerClient } from '@supabase/ssr';
import { NextResponse, type NextRequest } from 'next/server';

import {
  STAFF_SEEN_COOKIE,
  STAFF_SEEN_MAX_AGE_S,
  isStaffSessionIdle,
  readStaffSeen,
  sessionIdOf,
  writeStaffSeen,
} from '@/lib/idle';
import {
  DEVICE_COOKIE,
  DEVICE_COOKIE_MAX_AGE_S,
  isDeviceId,
  newDeviceId,
} from '@/lib/request-context';

const RETIRED_HOSTS = new Set(['admin.nexgapp.com']);

/**
 * Keeps the Supabase session fresh and keeps signed-out visitors out of the
 * console, and closes a session that has gone quiet.
 *
 * This is chrome, not security: every table the console reads is behind RLS
 * that checks staff_user and role_grant, so a forged cookie gets an empty
 * console rather than someone else's data. The redirect exists so a signed-out
 * staff member lands on sign-in instead of a page of blanks.
 *
 * The idle rule is the one piece here that is security rather than chrome:
 * it is enforced on the server, on every request, and cannot be bypassed by
 * keeping a tab open or blocking scripts. Each authenticated request touches
 * a last-seen cookie; a request that arrives more than STAFF_IDLE_TIMEOUT_MS
 * after the previous one ends the session, whatever the browser says.
 */
export async function middleware(request: NextRequest) {
  /*
   * The console's old address. It stays attached to this project so nobody
   * else can claim it, but it serves nothing and points nowhere: a bare 404
   * with no redirect, link or branding, so it never leads anyone to the
   * console's real address. The owner's decision, 2026-11-25.
   */
  if (RETIRED_HOSTS.has((request.headers.get('host') ?? '').toLowerCase())) {
    return new NextResponse('Not found', {
      status: 404,
      headers: {
        'Content-Type': 'text/plain; charset=utf-8',
        'Cache-Control': 'no-store',
        'X-Robots-Tag': 'noindex, nofollow',
      },
    });
  }
  let budget: ReturnType<typeof setTimeout> | undefined;
  const response =
    request.nextUrl.pathname === '/api/merchant-applications/review'
      ? await Promise.race([
          staffSessionMiddleware(request).catch(() =>
            reviewProblem(
              503,
              'session_unavailable',
              'Session verification is temporarily unavailable.',
            ),
          ),
          new Promise<NextResponse>((resolve) => {
            budget = setTimeout(
              () =>
                resolve(
                  reviewProblem(
                    504,
                    'session_timeout',
                    'Session verification timed out. No decision was sent.',
                  ),
                ),
              8000,
            );
          }),
        ]).finally(() => clearTimeout(budget))
      : await staffSessionMiddleware(request);
  /*
   * Every browser gets a random device id the first time it reaches the
   * console, before it can sign in, so its sign-in and every action after
   * it say which device they came from. See lib/request-context.ts.
   */
  if (!isDeviceId(request.cookies.get(DEVICE_COOKIE)?.value)) {
    response.cookies.set(DEVICE_COOKIE, newDeviceId(), {
      path: '/',
      httpOnly: true,
      sameSite: 'lax',
      secure: request.nextUrl.protocol === 'https:',
      maxAge: DEVICE_COOKIE_MAX_AGE_S,
    });
  }
  response.headers.set('Cache-Control', 'private, no-store, max-age=0');
  response.headers.set('CDN-Cache-Control', 'no-store');
  response.headers.set('Vercel-CDN-Cache-Control', 'no-store');
  response.headers.set('Pragma', 'no-cache');
  response.headers.set('Expires', '0');
  const vary = response.headers.get('Vary');
  if (!vary?.split(',').some((value) => value.trim().toLowerCase() === 'cookie'))
    response.headers.set('Vary', vary ? `${vary}, Cookie` : 'Cookie');
  return response;
}

function reviewProblem(status: number, code: string, detail: string) {
  const requestId = crypto.randomUUID();
  return NextResponse.json(
    {
      type: 'about:blank',
      title: status === 401 ? 'Session expired' : 'Session unavailable',
      status,
      code,
      detail,
      request_id: requestId,
    },
    { status, headers: { 'Content-Type': 'application/problem+json', 'X-Request-ID': requestId } },
  );
}

async function staffSessionMiddleware(request: NextRequest) {
  let response = NextResponse.next({ request });

  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;

  /*
   * Without these, createServerClient throws — and a throw in middleware is
   * MIDDLEWARE_INVOCATION_FAILED on every route the matcher covers, which is
   * every page. That error says nothing about what is wrong, so a deployment
   * missing one variable looks like a broken application rather than a
   * missing setting. Let the request through and let the page report it.
   */
  if (!url || !key) {
    console.error(
      'Supabase environment variables are not set. NEXT_PUBLIC_SUPABASE_URL and NEXT_PUBLIC_SUPABASE_ANON_KEY are required.',
    );
    return response;
  }

  const { pathname } = request.nextUrl;
  const isSignIn = pathname.startsWith('/sign-in');
  const isReviewApi = pathname === '/api/merchant-applications/review';
  const isWorkspace = /^\/accounting\/(?:workspace|example-workspace)(?:\/|$)/u.test(pathname);
  const redirected = (destination: URL) => {
    const result = NextResponse.redirect(destination);
    response.cookies.getAll().forEach((cookie) => result.cookies.set(cookie));
    return result;
  };
  const projectRef = new URL(url).hostname.split('.')[0];
  const authCookie = `sb-${projectRef}-auth-token`;
  const hasAuthCookie = request.cookies
    .getAll()
    .some(({ name }) => name === authCookie || name.startsWith(`${authCookie}.`));

  /*
   * An absent Supabase session cookie cannot identify a signed-in user.
   * Avoid a network validation call for the common anonymous request,
   * including first visits to sign-in; chunked Supabase cookies are covered.
   */
  if (!hasAuthCookie) {
    // The review handler returns authenticated Problem Details, not HTML.
    if (isSignIn || isReviewApi || isWorkspace) return response;

    const signInUrl = request.nextUrl.clone();
    signInUrl.pathname = '/sign-in';
    if (pathname !== '/') signInUrl.searchParams.set('next', pathname);
    return redirected(signInUrl);
  }

  const supabase = createServerClient(url, key, {
    cookies: {
      getAll() {
        return request.cookies.getAll();
      },
      setAll(cookiesToSet) {
        cookiesToSet.forEach(({ name, value }) => request.cookies.set(name, value));
        const previousCookies = response.cookies.getAll();
        response = NextResponse.next({ request });
        previousCookies.forEach((cookie) => response.cookies.set(cookie));
        cookiesToSet.forEach(({ name, value, options }) =>
          response.cookies.set(name, value, options),
        );
      },
    },
  });

  /*
   * Page requests read the session from the cookie (a network call only
   * when the token needs refreshing). Asking Supabase to vouch for it here
   * as well cost a round trip on every click and every prefetch, and the
   * page does that check anyway: requireStaff() calls getUser() and every
   * query runs under RLS with the same token. Sign-in and the review
   * command keep the full check, since they act on the answer here.
   */
  const strict = isSignIn || isReviewApi;
  const session = strict ? null : (await supabase.auth.getSession()).data.session;
  const user = strict
    ? (await supabase.auth.getUser()).data.user
    : session?.access_token
      ? { id: 'session' }
      : null;

  if (!user && !isSignIn) {
    if (isReviewApi || isWorkspace) return response;
    const url = request.nextUrl.clone();
    url.pathname = '/sign-in';
    // So the console returns them where they were headed.
    if (pathname !== '/') url.searchParams.set('next', pathname);
    return redirected(url);
  }

  // requireStaff sends an authenticated account without an active staff row
  // here. Let the sign-in page explain the denial instead of looping to /.
  if (user && isSignIn && request.nextUrl.searchParams.get('denied') !== '1') {
    const url = request.nextUrl.clone();
    url.pathname = '/';
    url.search = '';
    return redirected(url);
  }

  if (user) {
    /*
     * The idle gate. Last-seen travels with the request; a request that
     * arrives more than the timeout after the previous one closes the
     * session. The clock is the server's cookie trail, not the browser:
     * a tab left open, a laptop asleep, a script blocked — none of them
     * can keep the cookie young.
     *
     * Supabase's own token lifetime is a project-wide setting shared
     * with the public site, so the console cannot shorten it there. This
     * is the console's own rule, and it is deliberately stricter.
     *
     * The stamp names the sign-in session it was made in, so it can live
     * as long as that sign-in (an idle hour is still idle) while a new
     * sign-in, which has a new session id, starts clean.
     */
    const current = session ?? (await supabase.auth.getSession()).data.session;
    const signIn = sessionIdOf(current?.access_token) ?? 'unknown';
    const now = Date.now();
    if (
      isStaffSessionIdle(readStaffSeen(request.cookies.get(STAFF_SEEN_COOKIE)?.value), signIn, now)
    ) {
      /*
       * End the session rather than merely redirecting. Clearing the
       * auth cookies here means the next request cannot present them
       * again, so an idle timeout is a real sign-out, not a nag that a
       * still-valid cookie walks straight past.
       */
      const signInUrl = request.nextUrl.clone();
      signInUrl.pathname = '/sign-in';
      signInUrl.search = '';
      signInUrl.searchParams.set('idle', '1');

      const expired = isReviewApi
        ? reviewProblem(401, 'session_expired', 'Sign in again before reviewing an application.')
        : isWorkspace
          ? NextResponse.json(
              { error: 'Your staff session expired. Sign in to Admin again.' },
              { status: 401 },
            )
          : NextResponse.redirect(signInUrl);
      for (const cookie of request.cookies.getAll()) {
        if (cookie.name.startsWith('sb-')) {
          expired.cookies.set(cookie.name, '', { path: '/', maxAge: 0 });
        }
      }
      expired.cookies.set(STAFF_SEEN_COOKIE, '', { path: '/', maxAge: 0 });
      return expired;
    }

    response.cookies.set(STAFF_SEEN_COOKIE, writeStaffSeen(signIn, now), {
      path: '/',
      httpOnly: true,
      sameSite: 'lax',
      /*
       * As long as the sign-in can live, so an idle session never outlasts
       * its own stamp and reads as "never seen you". It used to expire after
       * ten minutes, which let any session idle longer than that carry on.
       */
      maxAge: STAFF_SEEN_MAX_AGE_S,
    });
  }

  return response;
}

export const config = {
  matcher: [
    '/accounting/workspace/:path*',
    '/accounting/example-workspace/:path*',
    '/((?!_next/static|_next/image|favicon.ico|.*\.(?:svg|png|jpg|jpeg|gif|webp)$).*)',
  ],
};
