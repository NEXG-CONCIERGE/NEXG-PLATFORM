/**
 * Finish some work after the response has gone, so the person is not kept
 * waiting for it (Next 14 has no `after()` yet).
 *
 * On Vercel the request context offers waitUntil, which keeps the function
 * alive until the promise settles; that is what @vercel/functions' waitUntil
 * reads too. Elsewhere (local dev, tests) the promise simply runs on.
 * Failures are swallowed: callers pass work that must never break a request.
 */
type RequestContext = {
  get?: () => { waitUntil?: (promise: Promise<unknown>) => void } | undefined;
};

export function afterResponse(work: Promise<unknown>): void {
  const settled = work.catch(() => undefined);
  const context = (globalThis as Record<symbol, RequestContext | undefined>)[
    Symbol.for('@vercel/request-context')
  ];
  context?.get?.()?.waitUntil?.(settled);
}
