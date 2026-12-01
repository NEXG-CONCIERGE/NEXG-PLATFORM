import { describe, expect, it } from 'vitest';

import {
  isEstablishedBusiness,
  skipsEmailStep,
  type EmailSkipInput,
  type OwnedBusiness,
} from './business-email-owner';
import {
  codeMatches,
  newCode,
  pendingCode,
  proofCovers,
  proofFor,
  sign,
  unsign,
  type PendingCode,
} from './business-email-proof';

const live: OwnedBusiness = {
  id: 'aaaaaaaa-0000-4000-8000-000000000001',
  status: 'live',
  reviewState: 'approved',
};
const approved: OwnedBusiness = {
  id: 'aaaaaaaa-0000-4000-8000-000000000002',
  status: 'applied',
  reviewState: 'approved',
};
const draft: OwnedBusiness = {
  id: 'aaaaaaaa-0000-4000-8000-000000000003',
  status: 'applied',
  reviewState: 'draft',
};
const pending: OwnedBusiness = {
  id: 'aaaaaaaa-0000-4000-8000-000000000004',
  status: 'applied',
  reviewState: 'pending',
};

function owner(overrides: Partial<EmailSkipInput> = {}): EmailSkipInput {
  return {
    anonymous: false,
    emailConfirmed: true,
    email: 'owner@example.com',
    businesses: [live],
    editingMerchantId: null,
    ...overrides,
  };
}

describe('who skips the email step', () => {
  it('a live merchant adding another business skips it', () => {
    expect(skipsEmailStep(owner())).toBe(true);
  });

  it('an approved (not yet live) merchant skips it too', () => {
    expect(skipsEmailStep(owner({ businesses: [approved] }))).toBe(true);
  });

  it('a live merchant resuming the draft of their second business skips it', () => {
    expect(skipsEmailStep(owner({ businesses: [live, draft], editingMerchantId: draft.id }))).toBe(
      true,
    );
  });

  it('matches the business being edited case-insensitively', () => {
    expect(
      skipsEmailStep(
        owner({ businesses: [live, draft], editingMerchantId: draft.id.toUpperCase() }),
      ),
    ).toBe(true);
  });

  it('a first-time applicant with no business keeps the email step', () => {
    expect(skipsEmailStep(owner({ businesses: [] }))).toBe(false);
  });

  it('a first-time applicant editing their only draft keeps it', () => {
    expect(skipsEmailStep(owner({ businesses: [draft], editingMerchantId: draft.id }))).toBe(false);
  });

  it('a merchant whose only other business is still in review keeps it', () => {
    expect(
      skipsEmailStep(owner({ businesses: [pending, draft], editingMerchantId: draft.id })),
    ).toBe(false);
  });

  it('editing the live business itself does not count as adding one', () => {
    expect(skipsEmailStep(owner({ businesses: [live], editingMerchantId: live.id }))).toBe(false);
  });

  it('an anonymous session keeps it', () => {
    expect(skipsEmailStep(owner({ anonymous: true }))).toBe(false);
  });

  it('an unconfirmed email keeps it', () => {
    expect(skipsEmailStep(owner({ emailConfirmed: false }))).toBe(false);
  });

  it('a login without an email keeps it', () => {
    expect(skipsEmailStep(owner({ email: null }))).toBe(false);
    expect(skipsEmailStep(owner({ email: '  ' }))).toBe(false);
  });

  it('a NexG staff login never gets it', () => {
    expect(skipsEmailStep(owner({ email: 'anita@nexgapp.com' }))).toBe(false);
    expect(skipsEmailStep(owner({ email: 'Anita@NEXGAPP.com ' }))).toBe(false);
  });

  it('paused, suspended or delisted businesses that were never approved do not count', () => {
    for (const status of ['paused', 'suspended', 'delisted', 'documents_pending'])
      expect(isEstablishedBusiness({ id: 'x', status, reviewState: null })).toBe(false);
    expect(isEstablishedBusiness({ id: 'x', status: 'live', reviewState: null })).toBe(true);
  });
});

describe('different business email codes and proofs', () => {
  const secret = 'test-secret';
  const user = 'user-1';
  const now = 1_000_000;

  it('codes are 8 digits', () => {
    for (let i = 0; i < 20; i++) expect(newCode()).toMatch(/^\d{8}$/);
  });

  it('accepts the right code for the same user and address only', () => {
    const code = '12345678';
    const pendingRow = pendingCode(secret, user, 'Shop@Example.com', code, now);
    expect(codeMatches(secret, pendingRow, user, 'shop@example.com', code, now + 1000)).toBe(true);
    expect(codeMatches(secret, pendingRow, user, 'shop@example.com', '12345679', now)).toBe(false);
    expect(codeMatches(secret, pendingRow, 'user-2', 'shop@example.com', code, now)).toBe(false);
    expect(codeMatches(secret, pendingRow, user, 'other@example.com', code, now)).toBe(false);
    expect(codeMatches('other-secret', pendingRow, user, 'shop@example.com', code, now)).toBe(
      false,
    );
  });

  it('a code expires after 10 minutes', () => {
    const pendingRow = pendingCode(secret, user, 'shop@example.com', '12345678', now);
    expect(
      codeMatches(secret, pendingRow, user, 'shop@example.com', '12345678', now + 10 * 60_000 + 1),
    ).toBe(false);
  });

  it('signed cookies cannot be altered', () => {
    const token = sign(secret, 'pending', pendingCode(secret, user, 'a@b.co', '12345678', now));
    expect(unsign<PendingCode>(secret, 'pending', token)?.u).toBe(user);
    expect(unsign(secret, 'proof', token)).toBeNull();
    expect(unsign('other', 'pending', token)).toBeNull();
    const [data, mac] = token.split('.');
    const forged = Buffer.from(
      JSON.stringify({ ...JSON.parse(Buffer.from(data!, 'base64url').toString()), u: 'user-2' }),
    ).toString('base64url');
    expect(unsign(secret, 'pending', `${forged}.${mac}`)).toBeNull();
    expect(unsign(secret, 'pending', undefined)).toBeNull();
    expect(unsign(secret, 'pending', 'garbage')).toBeNull();
  });

  it('a proof covers one user and one address for 7 days', () => {
    const proof = proofFor(user, 'Shop@Example.com', now);
    expect(proofCovers(proof, user, 'shop@example.com', now)).toBe(true);
    expect(proofCovers(proof, 'user-2', 'shop@example.com', now)).toBe(false);
    expect(proofCovers(proof, user, 'other@example.com', now)).toBe(false);
    expect(proofCovers(proof, user, 'shop@example.com', now + 7 * 86_400_000 + 1)).toBe(false);
    expect(proofCovers(null, user, 'shop@example.com', now)).toBe(false);
  });
});
