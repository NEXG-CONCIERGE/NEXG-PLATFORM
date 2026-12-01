/**
 * Which sidebar links may be loaded ahead of the click, and when.
 *
 * The console's pages are rendered on the server for the person asking, so
 * Next.js's automatic preload of every visible link fetched nothing of the
 * page (a 132-byte answer, measured on the live site on 1 Dec 2026) while
 * still costing about thirty requests per screen. The sidebar now preloads
 * one page: the one the pointer has settled on, or is being pressed.
 *
 * A preload renders the page exactly as opening it does. So a page whose
 * render records that somebody looked (an audit row for reading a guest
 * conversation or a customer's profile) must never be preloaded: resting the
 * pointer on a link is not opening it.
 */

/** How long the pointer rests on a link before its page is fetched. */
export const PRELOAD_DWELL_MS = 120;

/*
 * Pages whose render writes an audit row for the read (checked against the
 * live functions on 1 Dec 2026: rpc_stay_chat_staff_messages and
 * rpc_customer_profile). Add a path here before linking any other such page
 * from the sidebar.
 */
const RECORDS_THE_READ = ['/messaging/stays', '/customers/'];

/* Downloads and the embedded accounting workspace are not console pages. */
const NOT_A_PAGE = ['/accounting/workspace', '/accounting/example-workspace', '/api/'];

export function mayPreload(href: string): boolean {
  if (!href.startsWith('/') || href.startsWith('//')) return false;
  const path = href.split(/[?#]/u)[0] ?? '';
  if (/\/(?:export|pdf|report)$/u.test(path)) return false;
  return ![...RECORDS_THE_READ, ...NOT_A_PAGE].some((blocked) =>
    blocked.endsWith('/')
      ? path.startsWith(blocked)
      : path === blocked || path.startsWith(blocked + '/'),
  );
}
