'use server';

import { headers } from 'next/headers';
import { redirect } from 'next/navigation';

import { afterResponse } from '@/lib/after-response';
import { createClient } from '@/lib/supabase/server';

export interface SignInResult {
  ok: boolean;
  message: string;
  /** The security check refused the attempt, not the password. Worth one retry. */
  captcha?: boolean;
}

/**
 * Staff sign-in.
 *
 * Section 5.1 calls for Google Workspace with the domain restriction. That
 * needs OAuth credentials that do not exist yet, so this is email and
 * password against the same Supabase project — and the domain rule is applied
 * here, where section 5.1 says it belongs (configuration, not schema).
 *
 * Signing in is not authorisation. Whether this account can see a rider or
 * touch a document is decided by staff_user and role_grant through RLS, on
 * every query. A valid session with no staff row gets an empty console.
 */
export async function signIn(
  _prev: SignInResult | null,
  formData: FormData,
): Promise<SignInResult | undefined> {
  const email = String(formData.get('email') ?? '')
    .trim()
    .toLowerCase();
  const password = String(formData.get('password') ?? '');
  const next = String(formData.get('next') ?? '') || '/';

  if (!email || !password) {
    return { ok: false, message: 'Enter your work email and password.' };
  }

  const domain = process.env.STAFF_EMAIL_DOMAIN;
  if (domain && !email.endsWith(`@${domain}`)) {
    return { ok: false, message: `Use your @${domain} work account.` };
  }

  const supabase = createClient();
  const captcha = formData.get('captchaToken');
  const { error } = await supabase.auth.signInWithPassword({
    email,
    password,
    options: { captchaToken: typeof captcha === 'string' && captcha ? captcha : undefined },
  });

  /*
   * Supabase refuses a sign-in whose Turnstile token is missing or spent with
   * captcha_failed. That says nothing about the password, so it is not
   * logged as a bad one or reported as one.
   */
  if (error?.code === 'captcha_failed') {
    return {
      ok: false,
      captcha: true,
      message: 'The security check did not finish. Press Sign in again.',
    };
  }

  if (error?.status === 429) {
    return { ok: false, message: 'Too many sign-in attempts. Wait a moment and try again.' };
  }
  if (error?.name === 'AuthRetryableFetchError' || (error?.status ?? 0) >= 500) {
    return { ok: false, message: 'Staff sign-in is temporarily unavailable. Try again shortly.' };
  }

  /* Written after the response so the redirect does not wait for the audit
     write (about 0.3 s); afterResponse keeps the function alive until it lands. */
  afterResponse(record(supabase, email, error ? 'bad_password' : 'success'));

  if (error) {
    // Deliberately not "no such user" versus "wrong password": that tells an
    // attacker which staff emails exist.
    return { ok: false, message: 'That email and password do not match.' };
  }

  // Only ever to a path on this console — `next` comes from the query string.
  // A browser reads `/\host` as `//host`, so a backslash or control
  // character after the slash is refused as well.
  const local =
    /^\/(?![/\\])/.test(next) &&
    !next.includes('\\') &&
    ![...next].some((c) => c.charCodeAt(0) < 0x20);
  redirect(local ? next : '/');
}

export async function signOut() {
  const supabase = createClient();
  const { data } = await supabase.auth.getUser();

  if (data.user?.email) {
    await recordSignOut(supabase, 'signed_out');
  }

  await supabase.auth.signOut();
  redirect('/sign-in');
}

/**
 * The idle timeout's entry in the sign-in log. Same record as pressing
 * Out — the log answers "when did this session end", and "the console
 * closed it after inactivity" and "the person left" should not look
 * like different severities, only different facts.
 *
 * Called from the idle-signout route, not a form, so it is a plain
 * export with no client surface of its own.
 */
export async function recordIdleSignOut(_email: string) {
  const supabase = createClient();
  await recordSignOut(supabase, 'expired');
}

/**
 * Close this session's sign-in row. The session is the JWT's, so the
 * row closed is the one this browser opened and no other.
 *
 * It used to call the sign-in recorder with outcome "success", which
 * wrote a second sign-in rather than ending the first.
 */
async function recordSignOut(
  supabase: ReturnType<typeof createClient>,
  reason: 'signed_out' | 'expired',
) {
  try {
    await supabase.rpc('rpc_record_sign_out', { p_reason: reason });
  } catch {
    /* Never block a sign-out on the log either. */
  }
}

/**
 * Write the attempt down.
 *
 * Every one, including the refusals — those are the interesting
 * ones, and they are the only ones there is no session for, which
 * is why the RPC is reachable without one.
 *
 * Deliberately after the auth call and deliberately swallowed: a
 * log that cannot be written must not stop somebody signing in. The
 * gap shows on the Audit console as a quiet hour rather than as an
 * outage, which is the right way round.
 *
 * The address, user agent, device id and session are not passed
 * here: the database reads them from the request (see
 * lib/request-context.ts), so they are the same ones every later
 * action from this browser carries. The owner asked for addresses so
 * that people sharing one admin account can be told apart; they are
 * readable at full audit access only and cleared after 365 days.
 */
async function record(
  supabase: ReturnType<typeof createClient>,
  email: string,
  outcome: 'success' | 'bad_password',
) {
  try {
    const h = headers();
    const ua = h.get('user-agent') ?? '';

    await supabase.rpc('rpc_record_sign_in', {
      p_email: email,
      p_outcome: outcome,
      p_auth_method: 'password',
      p_mfa_used: false,
      p_ip_country: h.get('x-vercel-ip-country') ?? undefined,
      /*
       * A stable-ish handle for "this browser", from the things a
       * browser sends anyway. Not a fingerprint: no canvas, no
       * fonts, no screen. It is enough to say "a device we have
       * seen before" and not enough to follow somebody between
       * sites.
       */
      p_device_fingerprint: deviceId(ua, h.get('accept-language')),
      p_device_label: deviceLabel(ua),
      p_user_agent: undefined,
    });
  } catch {
    /* See above: never block a sign-in on the log. */
  }
}

function deviceLabel(ua: string): string {
  const browser = /Edg/i.test(ua)
    ? 'Edge'
    : /Firefox/i.test(ua)
      ? 'Firefox'
      : /SamsungBrowser/i.test(ua)
        ? 'Samsung Internet'
        : /Chrome|CriOS/i.test(ua)
          ? 'Chrome'
          : /Safari/i.test(ua)
            ? 'Safari'
            : 'Other';
  const os = /Android/i.test(ua)
    ? 'Android'
    : /iPhone|iPad/i.test(ua)
      ? 'iOS'
      : /Windows/i.test(ua)
        ? 'Windows'
        : /Mac OS/i.test(ua)
          ? 'macOS'
          : /Linux/i.test(ua)
            ? 'Linux'
            : 'Other';
  return `${browser} · ${os}`;
}

function deviceId(ua: string, lang: string | null): string {
  /* Hashed, and from coarse inputs only — the label above plus the
     language. Two people on the same model of phone share it, which
     is the point: it answers "a new device" without identifying
     one. */
  const basis = `${deviceLabel(ua)}|${(lang ?? '').split(',')[0] ?? ''}`;
  let h = 0;
  for (let i = 0; i < basis.length; i += 1) {
    h = (h * 31 + basis.charCodeAt(i)) | 0;
  }
  return `d${(h >>> 0).toString(36)}`;
}
