'use server';

import { cookies } from 'next/headers';

import { ownerEmailSkip } from '@/lib/business-email-owner';
import {
  CODE_COOKIE,
  CODE_TTL_MS,
  PROOF_COOKIE,
  PROOF_TTL_MS,
  RESEND_GAP_MS,
  codeMatches,
  newCode,
  normalEmail,
  pendingCode,
  proofCovers,
  proofFor,
  proofSecret,
  sign,
  unsign,
  type EmailProof,
  type PendingCode,
} from '@/lib/business-email-proof';
import { sendBusinessEmailCode } from '@/lib/email';
import { isNexgWorkEmail, NEXG_WORK_BUSINESS_MESSAGE } from '@/lib/nexg-work-email';
import { createClient } from '@/lib/supabase/server';

type Result = { ok: true; verified?: boolean } | { ok: false; message: string };

const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

function cookieOptions(maxAgeMs: number) {
  return {
    httpOnly: true,
    secure: process.env.NODE_ENV === 'production',
    sameSite: 'lax' as const,
    path: '/',
    maxAge: Math.floor(maxAgeMs / 1000),
  };
}

/** The signed-in owner who may use a different business email, or a refusal. */
async function eligibleOwner(merchantId: string | null) {
  const client = createClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user)
    return { message: 'Your session has ended. Sign in again to continue.' } as const;
  if (!(await ownerEmailSkip(client, data.user, merchantId)))
    return {
      message:
        'A different business email is for owners who already have a live business. Use your sign-in email.',
    } as const;
  return { user: data.user } as const;
}

function checkedMerchantId(value: unknown): string | null {
  return typeof value === 'string' && /^[0-9a-f-]{36}$/i.test(value) ? value.toLowerCase() : null;
}

/**
 * Email a code to a different business email. The login's own email is never
 * touched: no auth.updateUser here (30 Nov 2026).
 */
export async function requestBusinessEmailCode(
  email: string,
  merchantId?: string | null,
): Promise<Result> {
  const address = normalEmail(String(email ?? ''));
  if (!EMAIL.test(address) || address.length > 160)
    return { ok: false, message: 'Enter a valid email address.' };
  if (isNexgWorkEmail(address)) return { ok: false, message: NEXG_WORK_BUSINESS_MESSAGE };
  const secret = proofSecret();
  if (!secret)
    return {
      ok: false,
      message: 'A different email cannot be checked right now. Use your sign-in email.',
    };
  const owner = await eligibleOwner(checkedMerchantId(merchantId));
  if (!owner.user) return { ok: false, message: owner.message };
  if (address === normalEmail(owner.user.email ?? '')) return { ok: true, verified: true };
  const now = Date.now();
  /* Proved here already (within 7 days): no second code. */
  const proof = unsign<EmailProof>(secret, 'proof', cookies().get(PROOF_COOKIE)?.value);
  if (proofCovers(proof, owner.user.id, address, now)) return { ok: true, verified: true };
  const previous = unsign<PendingCode>(secret, 'pending', cookies().get(CODE_COOKIE)?.value);
  if (
    previous &&
    previous.u === owner.user.id &&
    previous.e === address &&
    now - previous.s < RESEND_GAP_MS
  )
    return {
      ok: false,
      message: 'We just sent a code to this address. Wait a minute, then try again.',
    };
  const code = newCode();
  const sent = await sendBusinessEmailCode(address, code);
  if (sent.status !== 'sent')
    return {
      ok: false,
      message: 'We could not send a code to this address. Try again, or use your sign-in email.',
    };
  cookies().set(
    CODE_COOKIE,
    sign(secret, 'pending', pendingCode(secret, owner.user.id, address, code, now)),
    cookieOptions(CODE_TTL_MS),
  );
  return { ok: true };
}

/** Check the code; on success remember that this login controls the address. */
export async function confirmBusinessEmailCode(
  email: string,
  code: string,
  merchantId?: string | null,
): Promise<Result> {
  const address = normalEmail(String(email ?? ''));
  const secret = proofSecret();
  if (!secret)
    return {
      ok: false,
      message: 'A different email cannot be checked right now. Use your sign-in email.',
    };
  const owner = await eligibleOwner(checkedMerchantId(merchantId));
  if (!owner.user) return { ok: false, message: owner.message };
  const pending = unsign<PendingCode>(secret, 'pending', cookies().get(CODE_COOKIE)?.value);
  const now = Date.now();
  if (!codeMatches(secret, pending, owner.user.id, address, String(code ?? ''), now))
    return {
      ok: false,
      message: 'That code is invalid or has expired. Request another code and try again.',
    };
  cookies().delete(CODE_COOKIE);
  cookies().set(
    PROOF_COOKIE,
    sign(secret, 'proof', proofFor(owner.user.id, address, now)),
    cookieOptions(PROOF_TTL_MS),
  );
  return { ok: true, verified: true };
}
