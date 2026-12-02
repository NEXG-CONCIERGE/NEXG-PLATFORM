import { cookies } from 'next/headers';

import { ownerEmailSkip } from '@/lib/business-email-owner';
import {
  PROOF_COOKIE,
  normalEmail,
  proofCovers,
  proofSecret,
  unsign,
  type EmailProof,
} from '@/lib/business-email-proof';
import type { createClient } from '@/lib/supabase/server';

/** What the merchant form needs to skip the email step for an established owner. */
export interface OwnerEmail {
  /** The login's own confirmed email: verified from the start. */
  login: string;
  /** A different address this login proved with a code, if any. */
  proven: string | null;
  /** Whether the "different email" choice can be offered on this server. */
  differentEmail: boolean;
}

/**
 * The owner-email props for the merchant form, or undefined when this user
 * keeps the ordinary email step (see business-email-owner).
 */
export async function ownerEmailProps(
  client: ReturnType<typeof createClient>,
  user: Parameters<typeof ownerEmailSkip>[1] | null | undefined,
  editingMerchantId?: string | null,
): Promise<OwnerEmail | undefined> {
  if (!user || user.is_anonymous || !user.email) return undefined;
  try {
    if (!(await ownerEmailSkip(client, user, editingMerchantId))) return undefined;
  } catch {
    return undefined;
  }
  const secret = proofSecret();
  let proven: string | null = null;
  if (secret) {
    try {
      const proof = unsign<EmailProof>(secret, 'proof', cookies().get(PROOF_COOKIE)?.value);
      if (proof && proofCovers(proof, user.id, proof.e, Date.now())) proven = proof.e;
    } catch {
      proven = null;
    }
  }
  return { login: normalEmail(user.email), proven, differentEmail: !!secret };
}
