import { describe, expect, it } from 'vitest';

import {
  signedCopyEmailGood,
  signedCopyEmailLine,
  type SignedCopyEmail,
} from './merchant-signed-copy-email';

const email = (over: Partial<SignedCopyEmail>): SignedCopyEmail => ({
  state: 'waiting',
  reference: 'NXG-DPA-8C2D4E6F1A3B',
  recipient: 'k•••@shop.example',
  recipient_source: 'business_email',
  reason: null,
  queued_at: '2026-12-01T08:00:00Z',
  sent_at: null,
  attempts: 0,
  last_error: null,
  sends: 1,
  can_resend: false,
  ...over,
});

describe('the signed copy emailed to the merchant, for staff', () => {
  it('names the masked address and which one it is', () => {
    expect(signedCopyEmailLine(email({}))).toBe(
      'Being emailed to k•••@shop.example (the business email), with the signed PDF attached.',
    );
    expect(
      signedCopyEmailLine(
        email({
          state: 'sent',
          recipient_source: 'owner_sign_in',
          sent_at: '2026-12-01T08:01:00Z',
        }),
      ),
    ).toMatch(/^Emailed to k•••@shop\.example \(the owner’s sign-in email\) 1 Dec 2026/);
  });

  it('says an agreement went with the live email, and counts that as fine', () => {
    const live = email({ state: 'with_live_email' });
    expect(signedCopyEmailLine(live)).toBe('Sent with the “business is live” email.');
    expect(signedCopyEmailGood(live)).toBe(true);
  });

  it('says why one did not go', () => {
    const skipped = email({
      state: 'skipped',
      reason: 'Signed before these emails began. Press Send again to send it now.',
    });
    expect(signedCopyEmailLine(skipped)).toBe(
      'Not emailed: Signed before these emails began. Press Send again to send it now.',
    );
    expect(signedCopyEmailGood(skipped)).toBe(false);
    expect(signedCopyEmailLine(email({ state: 'failed', last_error: 'Resend 422' }))).toBe(
      'Not emailed: it failed after its retries (Resend 422).',
    );
  });
});
