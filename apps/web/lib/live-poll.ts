/**
 * How often a page that is already live re-reads itself as a fallback.
 *
 * A re-read renders the whole page on the server again: the portal layout and
 * the page, about fourteen backend calls for the merchant Home. Realtime
 * already tells the page the moment a document changes, so while that
 * connection is up the timer is only a safety net and runs slowly. Without
 * the connection the timer is the only way the page stays current, so it
 * keeps its old pace.
 */
export const POLL_WITHOUT_LIVE_MS = 30_000;
export const POLL_WITH_LIVE_MS = 120_000;

export function pollEvery(liveConnected: boolean): number {
  return liveConnected ? POLL_WITH_LIVE_MS : POLL_WITHOUT_LIVE_MS;
}
