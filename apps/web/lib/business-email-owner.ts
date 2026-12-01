import { isNexgWorkEmail } from '@/lib/nexg-work-email';
import type { createClient } from '@/lib/supabase/server';

/**
 * Who skips the email step (step 3) of the merchant form.
 *
 * An owner who is already signed in with a confirmed email and already has a
 * business that is live, or approved by NexG, has proved their email once.
 * When they add another business (or come back to one they are adding), the
 * step is complete from the start, and they may choose a different email for
 * the new business, which they verify with a code. That address becomes the
 * business's contact email only: the login's own email never changes here
 * (30 Nov 2026 incident, 20270350000100).
 *
 * Everyone else (first-time applicants, anonymous sessions, unconfirmed
 * logins, staff) keeps the ordinary flow.
 */
export interface OwnedBusiness {
  id: string;
  /** merchant.status (partner_status). */
  status: string | null;
  /** merchant_application.review_state, if it has an application. */
  reviewState: string | null;
}

export interface EmailSkipInput {
  anonymous: boolean;
  emailConfirmed: boolean;
  email: string | null | undefined;
  businesses: OwnedBusiness[];
  /** The business this form is editing, if it has been saved already. */
  editingMerchantId?: string | null;
}

/** A business that counts: live now, or approved by NexG. */
export function isEstablishedBusiness(business: OwnedBusiness): boolean {
  return business.status === 'live' || business.reviewState === 'approved';
}

export function skipsEmailStep(input: EmailSkipInput): boolean {
  if (input.anonymous || !input.emailConfirmed) return false;
  const email = input.email?.trim() ?? '';
  if (!email || isNexgWorkEmail(email)) return false;
  const editing = input.editingMerchantId?.toLowerCase() ?? null;
  /* The business being edited must itself still be in progress, and the
     owner needs another one that is established. */
  const current = editing
    ? input.businesses.find((business) => business.id.toLowerCase() === editing)
    : undefined;
  if (current && isEstablishedBusiness(current)) return false;
  return input.businesses.some(
    (business) => business.id.toLowerCase() !== editing && isEstablishedBusiness(business),
  );
}

type Client = ReturnType<typeof createClient>;
const WORKSPACE_ROLES = ['owner', 'manager'];

/**
 * The businesses this user owns or manages, with their status and review
 * state. Any read that fails gives an empty list, so the form falls back to
 * the ordinary email step rather than skipping it.
 */
export async function loadOwnedBusinesses(
  client: Client,
  userId: string,
): Promise<OwnedBusiness[]> {
  const members = await client
    .from('merchant_user')
    .select('role, merchant:merchant_id(id,status)')
    .eq('user_id', userId);
  if (members.error || !members.data) return [];
  const rows = (
    members.data as unknown as Array<{
      role: string;
      merchant: { id: string; status: string | null } | null;
    }>
  ).filter((row) => row.merchant && WORKSPACE_ROLES.includes(row.role));
  if (!rows.length) return [];
  const ids = rows.map((row) => row.merchant!.id);
  const applications = await client
    .from('merchant_application')
    .select('merchant_id, review_state')
    .in('merchant_id', ids);
  const reviews = new Map<string, string>();
  if (!applications.error)
    for (const row of (applications.data ?? []) as Array<{
      merchant_id: string;
      review_state: string;
    }>)
      reviews.set(row.merchant_id, row.review_state);
  return rows.map((row) => ({
    id: row.merchant!.id,
    status: row.merchant!.status,
    reviewState: reviews.get(row.merchant!.id) ?? null,
  }));
}

/** The signed-in user's skip, read fresh from the database. */
export async function ownerEmailSkip(
  client: Client,
  user: {
    id: string;
    is_anonymous?: boolean;
    email?: string | null;
    email_confirmed_at?: string | null;
  },
  editingMerchantId?: string | null,
): Promise<boolean> {
  const base = {
    anonymous: user.is_anonymous === true,
    emailConfirmed: !!user.email_confirmed_at,
    email: user.email,
    editingMerchantId: editingMerchantId ?? null,
  };
  /* Cheap refusals first: no reads for anonymous or unconfirmed sessions. */
  if (!skipsEmailStep({ ...base, businesses: [{ id: '-', status: 'live', reviewState: null }] }))
    return false;
  return skipsEmailStep({ ...base, businesses: await loadOwnedBusinesses(client, user.id) });
}
