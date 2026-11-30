import type { AccountingAccess } from './accounting-access';

const engineBase = 'https://booking.nexgapp.com/accounting-runtime/';
const workspace = '/accounting/workspace';
// The native API accepts document inputs for these checks and downloads as POST bodies.
const readOnlyPosts = new Set([
  'api/accounting-document-check',
  'api/invoice-draft-transfers/preview',
  'api/invoice-draft-transfers/export',
  'api/invoice-document-archive',
]);
const privateHeaders = {
  'Cache-Control': 'private, no-store, max-age=0',
  'Vercel-CDN-Cache-Control': 'no-store',
  'X-Content-Type-Options': 'nosniff',
  'Referrer-Policy': 'no-referrer',
  'X-Frame-Options': 'SAMEORIGIN',
};

export function accountingProblem(status: number, error: string) {
  return Response.json({ error }, { status, headers: privateHeaders });
}

type Session = { token: string; access: AccountingAccess };

function sameAdminOrigin(request: Request, url: URL) {
  // Next may reconstruct request.url with its internal hostname. Host identifies
  // the authority the browser reached; X-Forwarded-Host is not used for this check.
  const host = (request.headers.get('host') ?? url.host).toLowerCase();
  const origin = request.headers.get('origin');
  if (origin === 'https://' + host) return true;
  const loopback = /^(?:localhost|127\.0\.0\.1|\[::1\])(?::\d+)?$/u.test(host);
  return loopback && url.protocol === 'http:' && origin === 'http://' + host;
}

export async function proxyAccounting(
  request: Request,
  parts: string[],
  session: Session,
  send: typeof fetch = fetch,
) {
  const url = new URL(request.url);
  if (parts.some((part) => !part || part === '.' || part === '..' || /[%/\\]/u.test(part))) {
    return accountingProblem(400, 'Invalid accounting resource.');
  }
  const reading = request.method === 'GET' || request.method === 'HEAD';
  const preview = request.method === 'POST' && readOnlyPosts.has(parts.join('/'));
  if (!reading && (!sameAdminOrigin(request, url) || (!preview && session.access !== 'full'))) {
    return accountingProblem(403, 'This request cannot change accounting records.');
  }
  const target = new URL(parts.map(encodeURIComponent).join('/'), engineBase);
  target.search = url.search;

  const headers = new Headers({ Authorization: `Bearer ${session.token}` });
  for (const name of [
    'accept',
    'content-type',
    'idempotency-key',
    'if-match',
    'range',
    'if-range',
  ]) {
    const value = request.headers.get(name);
    if (value) headers.set(name, value);
  }
  try {
    // Undici needs duplex when forwarding a request stream, including multipart uploads.
    const init: RequestInit & { duplex?: 'half' } = {
      method: request.method,
      headers,
      cache: 'no-store',
      redirect: 'manual',
      signal: AbortSignal.timeout(25_000),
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
    ]) {
      const value = result.headers.get(name);
      if (value) output.set(name, value);
    }
    const location = result.headers.get('location');
    if (location && result.status >= 300 && result.status < 400) {
      const next = new URL(location, target);
      if (!next.href.startsWith(engineBase))
        return accountingProblem(502, 'The accounting service returned an invalid redirect.');
      output.set('location', `${workspace}/${next.href.slice(engineBase.length)}`);
    }
    // Only the native index is an executable document. Uploaded documents and
    // upstream infrastructure error pages cannot run scripts on the admin origin.
    const isIndex =
      result.ok && parts.length === 0 && output.get('content-type')?.startsWith('text/html');
    output.set(
      'Content-Security-Policy',
      isIndex
        ? "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; connect-src 'self'; frame-ancestors 'self'; base-uri 'self'; object-src 'none'; form-action 'self'; worker-src 'none'"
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
