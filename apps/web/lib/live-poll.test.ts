import { describe, expect, it } from 'vitest';

import { POLL_WITHOUT_LIVE_MS, POLL_WITH_LIVE_MS, pollEvery } from './live-poll';

describe('the fallback re-read of a live page', () => {
  it('keeps its pace when Realtime is not connected', () => {
    expect(pollEvery(false)).toBe(POLL_WITHOUT_LIVE_MS);
    expect(POLL_WITHOUT_LIVE_MS).toBe(30_000);
  });

  it('slows down while Realtime is delivering changes', () => {
    expect(pollEvery(true)).toBe(POLL_WITH_LIVE_MS);
    expect(POLL_WITH_LIVE_MS).toBeGreaterThanOrEqual(4 * POLL_WITHOUT_LIVE_MS);
  });
});
