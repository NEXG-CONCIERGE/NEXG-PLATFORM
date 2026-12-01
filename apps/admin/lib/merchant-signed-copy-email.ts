import type { Database } from '@nexg/db';
import type { SupabaseClient } from '@supabase/supabase-js';

/**
 * The email that sends the merchant each document NexG signed (the merchant
 * agreement and the DPA), with the signed PDF attached, for safe keeping
 * (20270371000100). The database sends it by itself within a minute or two
 * of the signing, once per signed document; an agreement signed for a live
 * business goes with the "business is live" email instead. Staff see where
 * it stands here and can send it again when it did not go.
 */

type Client = SupabaseClient<Database>;

export type SignedCopyDocument = 'agreement' | 'dpa';

export type SignedCopyEmailState =
  | 'not_queued'
  | 'waiting'
  | 'sent'
  | 'failed'
  | 'skipped'
  | 'error'
  | 'with_live_email';

export interface SignedCopyEmail {
  state: SignedCopyEmailState;
  reference: string | null;
  /** Masked: a•••@example.com. */
  recipient: string | null;
  recipient_source: 'business_email' | 'owner_sign_in' | null;
  reason: string | null;
  queued_at: string | null;
  sent_at: string | null;
  attempts: number | null;
  last_error: string | null;
  sends: number;
  can_resend: boolean;
}

/** What rpc_merchant_signed_copy_email returns: null for a document not signed. */
export type SignedCopyEmails = Record<SignedCopyDocument, SignedCopyEmail | null>;

export async function signedCopyEmails(
  client: Client,
  merchantId: string,
): Promise<{ emails: SignedCopyEmails | null; error: string | null }> {
  const { data, error } = await client.rpc('rpc_merchant_signed_copy_email', {
    p_merchant_id: merchantId,
  });
  if (error) return { emails: null, error: error.message };
  return { emails: data as unknown as SignedCopyEmails, error: null };
}

const SOURCE: Record<string, string> = {
  business_email: 'the business email',
  owner_sign_in: 'the owner’s sign-in email',
};

const day = (iso: string) =>
  new Date(iso).toLocaleString('en-KE', {
    dateStyle: 'medium',
    timeStyle: 'short',
    timeZone: 'Africa/Nairobi',
  });

/** One line for staff under the signed copy: where its email stands. */
export function signedCopyEmailLine(email: SignedCopyEmail): string {
  const source = email.recipient_source ? SOURCE[email.recipient_source] : null;
  const to = email.recipient
    ? source
      ? `${email.recipient} (${source})`
      : email.recipient
    : 'the merchant';
  switch (email.state) {
    case 'sent':
      return `Emailed to ${to}${email.sent_at ? ` ${day(email.sent_at)}` : ''}, with the signed PDF attached.`;
    case 'waiting':
      return `Being emailed to ${to}, with the signed PDF attached${
        email.attempts && email.last_error
          ? `. Attempt ${email.attempts} of 5 failed: ${email.last_error}`
          : ''
      }.`;
    case 'with_live_email':
      return 'Sent with the “business is live” email.';
    case 'failed':
      return `Not emailed: it failed after its retries${email.last_error ? ` (${email.last_error})` : ''}.`;
    case 'skipped':
      return `Not emailed: ${email.reason ?? 'it was skipped.'}`;
    case 'error':
      return `Not emailed: it could not be queued${email.reason ? ` (${email.reason})` : ''}.`;
    default:
      return 'Not emailed yet.';
  }
}

export function signedCopyEmailGood(email: SignedCopyEmail): boolean {
  return email.state === 'sent' || email.state === 'waiting' || email.state === 'with_live_email';
}
