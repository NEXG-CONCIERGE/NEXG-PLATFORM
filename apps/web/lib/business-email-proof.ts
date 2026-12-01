import { createHmac, randomInt, timingSafeEqual } from 'node:crypto';

/**
 * Codes and proofs for a different business email (see business-email-owner).
 *
 * A signed-in owner's login keeps its own email, so this code cannot be a
 * Supabase email-change OTP. NexG sends the code itself and keeps no table:
 * the pending code (as a keyed hash) and, once checked, the proof that this
 * login controls the address, each live in a signed httpOnly cookie bound to
 * the user's id. The application route accepts a submit whose business email
 * is the login's own confirmed email or one proved here.
 *
 * Codes are 8 digits and last 10 minutes; proofs last 7 days.
 */
export const CODE_COOKIE = 'nexg_business_email_code';
export const PROOF_COOKIE = 'nexg_business_email_proof';
export const CODE_TTL_MS = 10 * 60 * 1000;
export const PROOF_TTL_MS = 7 * 24 * 60 * 60 * 1000;
/** One email a minute to the same address. */
export const RESEND_GAP_MS = 60 * 1000;

export interface PendingCode {
  u: string;
  e: string;
  /** Keyed hash of the code. */
  h: string;
  /** Expires at (ms). */
  x: number;
  /** Sent at (ms). */
  s: number;
}

export interface EmailProof {
  u: string;
  e: string;
  x: number;
}

export function normalEmail(email: string): string {
  return email.trim().toLowerCase();
}

function mac(secret: string, label: string, value: string): string {
  return createHmac('sha256', secret).update(`${label}\n${value}`).digest('base64url');
}

function same(left: string, right: string): boolean {
  const a = Buffer.from(left);
  const b = Buffer.from(right);
  return a.length === b.length && timingSafeEqual(a, b);
}

export function sign(secret: string, label: string, body: object): string {
  const data = Buffer.from(JSON.stringify(body)).toString('base64url');
  return `${data}.${mac(secret, label, data)}`;
}

export function unsign<T>(secret: string, label: string, token: string | undefined): T | null {
  if (!token) return null;
  const [data, signature, extra] = token.split('.');
  if (!data || !signature || extra !== undefined) return null;
  if (!same(signature, mac(secret, label, data))) return null;
  try {
    return JSON.parse(Buffer.from(data, 'base64url').toString('utf8')) as T;
  } catch {
    return null;
  }
}

export function newCode(): string {
  return String(randomInt(0, 100_000_000)).padStart(8, '0');
}

export function pendingCode(
  secret: string,
  userId: string,
  email: string,
  code: string,
  now: number,
): PendingCode {
  const e = normalEmail(email);
  return {
    u: userId,
    e,
    h: mac(secret, 'code', `${userId}\n${e}\n${code}`),
    x: now + CODE_TTL_MS,
    s: now,
  };
}

export function codeMatches(
  secret: string,
  pending: PendingCode | null,
  userId: string,
  email: string,
  code: string,
  now: number,
): boolean {
  if (!pending || pending.u !== userId || pending.e !== normalEmail(email) || now > pending.x)
    return false;
  if (!/^\d{8}$/.test(code)) return false;
  return same(pending.h, mac(secret, 'code', `${userId}\n${pending.e}\n${code}`));
}

export function proofFor(userId: string, email: string, now: number): EmailProof {
  return { u: userId, e: normalEmail(email), x: now + PROOF_TTL_MS };
}

export function proofCovers(
  proof: EmailProof | null,
  userId: string,
  email: string,
  now: number,
): boolean {
  return !!proof && proof.u === userId && proof.e === normalEmail(email) && now <= proof.x;
}

/**
 * The signing key, derived from a server-only secret. Null where the server
 * has none (then the "different email" choice is not offered).
 */
export function proofSecret(): string | null {
  const root = process.env.SUPABASE_SERVICE_ROLE_KEY;
  return root ? mac(root, 'nexg-business-email', 'v1') : null;
}
