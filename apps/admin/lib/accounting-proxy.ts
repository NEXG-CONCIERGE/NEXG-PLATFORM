import type { AccountingAccess } from './accounting-access';
import { nativeCookies, setAccountingCookies } from './accounting-cookies';
import { accountingMounts, type AccountingBook } from './accounting-mounts';

const canonicalAdmin = 'https://control.nexgapp.com';
const privateHeaders = {
  'Cache-Control': 'private, no-store, max-age=0',
  'Vercel-CDN-Cache-Control': 'no-store',
  'X-Content-Type-Options': 'nosniff',
  'Referrer-Policy': 'strict-origin-when-cross-origin',
  'X-Frame-Options': 'SAMEORIGIN',
};

export function accountingProblem(status: number, error: string) {
  return Response.json({ error }, { status, headers: privateHeaders });
}

type Session = { token: string; access: AccountingAccess };

function sameAdminOrigin(request: Request, url: URL) {
  // Next can reconstruct request.url with its internal hostname.
  const host = (request.headers.get('host') ?? url.host).toLowerCase();
  const origin = request.headers.get('origin');
  if (origin === 'https://' + host) return true;
  const loopback = /^(?:localhost|127\.0\.0\.1|\[::1\])(?::\d+)?$/u.test(host);
  return loopback && url.protocol === 'http:' && origin === 'http://' + host;
}

export async function proxyAccounting(
  request: Request,
  book: AccountingBook,
  parts: string[],
  session: Session,
  send: typeof fetch = fetch,
) {
  const url = new URL(request.url);
  const mount = accountingMounts[book];
  if (parts.some((part) => !part || part === '.' || part === '..' || /[%/\\]/u.test(part))) {
    return accountingProblem(400, 'Invalid accounting resource.');
  }
  const reading = request.method === 'GET' || request.method === 'HEAD';
  // Filtering and pagination are Livewire POSTs. Laravel authorizes each
  // component action against its signed snapshot and the verified Finance grant.
  const update =
    request.method === 'POST' && /^livewire-[0-9a-f]{8}\/update$/u.test(parts.join('/'));
  if (!reading && (!sameAdminOrigin(request, url) || (!update && session.access !== 'full'))) {
    return accountingProblem(403, 'This request cannot change accounting records.');
  }
  const target = new URL(parts.map(encodeURIComponent).join('/'), mount.upstream);
  target.search = url.search;
  const headers = new Headers({
    Authorization: 'Bearer ' + session.token,
    'X-Forwarded-Host': 'control.nexgapp.com',
    'X-Forwarded-Proto': 'https',
    'X-Forwarded-Prefix': mount.path,
  });
  if (!reading) headers.set('Origin', canonicalAdmin);
  const referer = request.headers.get('referer');
  if (referer && URL.canParse(referer)) {
    const previous = new URL(referer);
    if (
      previous.host === (request.headers.get('host') ?? url.host) &&
      (previous.pathname === mount.path || previous.pathname.startsWith(mount.path + '/'))
    ) {
      headers.set('Referer', canonicalAdmin + previous.pathname + previous.search);
    }
  }
  const cookie = nativeCookies(request.headers.get('cookie') ?? '', book);
  if (cookie) headers.set('Cookie', cookie);
  for (const name of [
    'accept',
    'content-type',
    'range',
    'if-range',
    'if-match',
    'idempotency-key',
    'x-livewire',
    'x-livewire-navigate',
    'x-requested-with',
    'x-csrf-token',
    'x-xsrf-token',
  ]) {
    const value = request.headers.get(name);
    if (value !== null) headers.set(name, value);
  }
  try {
    // Undici requires duplex for streaming a request, including multipart uploads.
    const init: RequestInit & { duplex?: 'half' } = {
      method: request.method,
      headers,
      cache: 'no-store',
      redirect: 'manual',
      signal: AbortSignal.timeout(45_000),
    };
    if (!reading && request.body) {
      init.body = request.body;
      init.duplex = 'half';
    }
    const result = await send(target, init);
    const output = new Headers(privateHeaders);
    for (const name of [
      'content-type',
      'content-disposition',
      'accept-ranges',
      'content-range',
      'etag',
      'retry-after',
      'x-livewire',
      'x-livewire-stream',
    ]) {
      const value = result.headers.get(name);
      if (value !== null) output.set(name, value);
    }
    setAccountingCookies(result.headers, output, book);
    const location = result.headers.get('location');
    if (location && result.status >= 300 && result.status < 400) {
      const next = new URL(location, target);
      if (next.href.startsWith(mount.upstream)) {
        output.set('location', mount.path + '/' + next.href.slice(mount.upstream.length));
      } else if (
        next.origin === canonicalAdmin &&
        (next.pathname === mount.path || next.pathname.startsWith(mount.path + '/'))
      ) {
        output.set('location', next.pathname + next.search + next.hash);
      } else {
        return accountingProblem(502, 'The accounting service returned an invalid redirect.');
      }
    }
    // Blade emits inline scripts and Alpine evaluates expressions on native
    // panel pages. File previews and upstream errors remain sandboxed documents.
    const isPanel =
      result.ok &&
      parts[0] === 'admin' &&
      parts[1] === 'accounting' &&
      output.get('content-type')?.startsWith('text/html') &&
      !output.has('content-disposition');
    output.set(
      'Content-Security-Policy',
      isPanel
        ? "default-src 'self'; script-src 'self' 'unsafe-inline' 'unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; connect-src 'self'; media-src 'self' blob:; frame-src 'self' blob:; frame-ancestors 'self'; base-uri 'self'; object-src 'none'; form-action 'self'; worker-src 'self' blob:"
        : "sandbox; default-src 'none'; frame-ancestors 'self'",
    );
    return new Response(request.method === 'HEAD' ? null : result.body, {
      status: result.status,
      headers: output,
    });
  } catch {
    return accountingProblem(503, 'The accounting service is unavailable. Try again.');
  }
}
