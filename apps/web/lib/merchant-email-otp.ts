import type { SupabaseClient } from '@supabase/supabase-js';

type EmailAuth = Pick<
  SupabaseClient['auth'],
  'getUser' | 'updateUser' | 'verifyOtp' | 'refreshSession'
>;

/** nexgapp.com addresses are NexG work logins: console only, never a business. */
export function isNexgWorkEmail(email: string | null | undefined): boolean {
  return /@nexgapp\.com\s*$/i.test(email ?? '');
}

export const NEXG_WORK_EMAIL_MESSAGE =
  "nexgapp.com emails are NexG staff logins and sign in to the console at control.nexgapp.com. Use the business owner's own email.";

export function isMerchantEmailCode(code: string): boolean {
  return /^(?:\d{6}|\d{8})$/.test(code);
}

function sameEmail(left: string | undefined | null, right: string): boolean {
  return left?.trim().toLowerCase() === right.trim().toLowerCase();
}

function providerMessage(
  error: { status?: number; code?: string } | null,
  fallback: string,
): string {
  /* The address already belongs to another NexG login (a customer, staff or
     partner account). Auth refuses to move it onto this applicant. */
  if (error?.code === 'email_exists' || error?.code === 'user_already_exists')
    return 'This email already has a NexG account. Sign in with it at nexgapp.com/merchants/sign-in to apply, or use a different business email.';
  if (error?.status === 429 || error?.code?.includes('rate_limit'))
    return 'Too many requests. Please wait a minute before trying again.';
  return fallback;
}

/** Never create or sign into a second account while an application belongs to this one. */
async function currentApplicant(auth: EmailAuth, actorId: string) {
  const { data, error } = await auth.getUser();
  if (error || !data.user || data.user.id !== actorId)
    throw new Error('Your registration session has changed. Return to Home for help.');
  return data.user;
}

/** Request an email-change OTP on the existing applicant, preserving its ID. */
export async function requestMerchantEmailCode(auth: EmailAuth, actorId: string, email: string) {
  if (isNexgWorkEmail(email)) throw new Error(NEXG_WORK_EMAIL_MESSAGE);
  const user = await currentApplicant(auth, actorId);
  /* A signed-in account (a customer, a merchant adding a business, a staff
     member) keeps its own login email. Changing it here moved a staff
     member's login onto a merchant's address (30 Nov 2026), so only an
     anonymous applicant ever has an email set by this form. */
  if (!user.is_anonymous) {
    if (sameEmail(user.email, email) && user.email_confirmed_at) return 'verified' as const;
    throw new Error(
      `You are signed in as ${user.email ?? 'another account'}. Use that as the business email, or sign out to register a business with a different email.`,
    );
  }
  if (sameEmail(user.new_email, email)) return 'pending' as const;
  const { data, error } = await auth.updateUser({ email: email.trim().toLowerCase() });
  if (error)
    throw new Error(
      providerMessage(
        error,
        'We could not send a verification code. Please try again or contact support.',
      ),
    );
  if (!data.user || data.user.id !== actorId || !sameEmail(data.user.new_email, email))
    throw new Error(
      'We could not confirm that verification is required. Return to Home and contact support.',
    );
  return 'sent' as const;
}

export async function resendMerchantEmailCode(auth: EmailAuth, actorId: string, email: string) {
  const user = await currentApplicant(auth, actorId);
  if (!user.is_anonymous)
    throw new Error('A signed-in account keeps its own email. Sign out to use a different one.');
  if (!sameEmail(user.new_email, email))
    throw new Error('This verification request has changed. Return to Home and try again.');
  const { data, error } = await auth.updateUser({ email: email.trim().toLowerCase() });
  if (error)
    throw new Error(providerMessage(error, 'We could not send a new code. Please try again.'));
  if (!data.user || data.user.id !== actorId || !sameEmail(data.user.new_email, email))
    throw new Error(
      'We could not confirm your verification request. Return to Home and contact support.',
    );
}

export async function verifyMerchantEmailCode(
  auth: EmailAuth,
  actorId: string,
  email: string,
  code: string,
) {
  const user = await currentApplicant(auth, actorId);
  if (!sameEmail(user.new_email, email))
    throw new Error('This verification request has changed. Return to Home and try again.');
  if (!isMerchantEmailCode(code)) throw new Error('Enter the complete 6- or 8-digit code.');
  const { data, error } = await auth.verifyOtp({
    type: 'email_change',
    email: email.trim().toLowerCase(),
    token: code,
  });
  if (error)
    throw new Error(
      providerMessage(
        error,
        'That code is invalid or has expired. Request another code and try again.',
      ),
    );
  if (
    !data.user ||
    data.user.id !== actorId ||
    data.user.is_anonymous ||
    !data.user.email_confirmed_at ||
    !sameEmail(data.user.email, email)
  )
    throw new Error('We could not confirm your account. Return to Home and contact support.');
  const refreshed = await auth.refreshSession();
  if (
    refreshed.error ||
    !refreshed.data.user ||
    refreshed.data.user.id !== actorId ||
    refreshed.data.user.is_anonymous ||
    !refreshed.data.user.email_confirmed_at
  )
    throw new Error(
      'Your email was checked, but your session could not be refreshed. Return to Home and try again.',
    );
}
