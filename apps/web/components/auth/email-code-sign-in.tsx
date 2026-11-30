'use client';

import { Button, Card, Input, getCaptchaToken } from '@nexg/ui';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useEffect, useState, type FormEvent } from 'react';

import { finishEmailCodeSignIn } from '@/app/(customer)/sign-in/actions';
import { goTo } from '@/components/auth/password-recovery';
import { EmailVerificationCard } from '@/components/onboarding/email-verification-card';
import { SIGN_IN_EMAIL_KEY, signInHref, type Portal } from '@/lib/auth-portals';
import { EMAIL_RATE_LIMIT_MESSAGE } from '@/lib/merchant-welcome';
import { createClient } from '@/lib/supabase/client';
import { isNexgWorkEmail, NEXG_WORK_EMAIL_MESSAGE } from '@/lib/nexg-work-email';

const COPY: Record<Portal, { eyebrow: string; landing: string }> = {
  customer: { eyebrow: 'NexG account', landing: 'Continue' },
  merchant: { eyebrow: 'Merchant workspace', landing: 'Open workspace' },
  rider: { eyebrow: 'Rider dashboard', landing: 'Open dashboard' },
  host: { eyebrow: 'Host workspace', landing: 'Open workspace' },
};

/** Do not abandon an application owned by the current temporary identity. */
async function checkCurrentApplication() {
  const client = createClient();
  const { data, error } = await client.auth.getUser();
  if (error && error.name !== 'AuthSessionMissingError')
    throw new Error('We could not check your current session. Please try again.');
  if (!data.user?.is_anonymous) return;
  const home = await client.rpc('fn_partner_home');
  if (home.error)
    throw new Error('We could not check your saved application. Return to Home and try again.');
  if ((home.data as { kind?: string } | null)?.kind)
    throw new Error(
      'An application is saved in this browser. Verify your email on it first to keep it connected.',
    );
}

async function sendSignInCode(email: string) {
  if (isNexgWorkEmail(email)) throw new Error(NEXG_WORK_EMAIL_MESSAGE);
  await checkCurrentApplication();
  const { error } = await createClient().auth.signInWithOtp({
    email,
    options: { shouldCreateUser: false, captchaToken: await getCaptchaToken() },
  });
  // Respond the same way for a missing account so addresses cannot be enumerated.
  if (error && error.code !== 'user_not_found' && error.code !== 'otp_disabled')
    throw new Error(
      error.status === 429
        ? EMAIL_RATE_LIMIT_MESSAGE
        : 'We could not send a code. Please try again.',
    );
}

/**
 * Sign in with a one-time code sent by email, on any portal. Works for
 * every account with a confirmed email, including the ones made through the
 * rider, host and business forms that never set a password.
 */
export function EmailCodeSignIn({ portal, next }: { portal: Portal; next?: string }) {
  const router = useRouter();
  const [email, setEmail] = useState('');
  const [sentTo, setSentTo] = useState('');
  const [pending, setPending] = useState(false);
  const [verified, setVerified] = useState(false);
  const [error, setError] = useState('');
  const copy = COPY[portal];

  useEffect(() => {
    try {
      const saved = window.sessionStorage.getItem(SIGN_IN_EMAIL_KEY);
      if (saved) setEmail(saved);
    } catch {
      /* storage blocked: the visitor types the email */
    }
  }, []);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (pending) return;
    setPending(true);
    setError('');
    try {
      const address = email.trim().toLowerCase();
      await sendSignInCode(address);
      setSentTo(address);
    } catch (cause) {
      setError(
        cause instanceof Error ? cause.message : 'We could not send a code. Please try again.',
      );
    } finally {
      setPending(false);
    }
  }

  async function land() {
    setPending(true);
    setError('');
    try {
      const result = await finishEmailCodeSignIn(portal, next);
      if (!result.ok || !result.redirectTo) {
        setError(result.message);
        return;
      }
      try {
        window.sessionStorage.removeItem(SIGN_IN_EMAIL_KEY);
      } catch {
        /* nothing to clear */
      }
      goTo(router, result.redirectTo);
      router.refresh();
    } catch {
      setError('You signed in, but we could not load your account. Try again shortly.');
    } finally {
      setPending(false);
    }
  }

  if (verified)
    return (
      <Card className="p-7 sm:p-8">
        <h1 className="text-ink text-xl font-extrabold">You are signed in</h1>
        {error && (
          <p role="alert" className="mt-3 text-sm">
            {error}
          </p>
        )}
        <Button className="mt-4" disabled={pending} onClick={() => void land()}>
          {pending ? 'Checking…' : copy.landing}
        </Button>
        <button
          type="button"
          className="text-ink mt-5 w-full text-center text-sm font-bold underline"
          onClick={() => {
            setVerified(false);
            setSentTo('');
            setError('');
          }}
        >
          Use a different email
        </button>
      </Card>
    );

  if (sentTo)
    return (
      <>
        <EmailVerificationCard
          email={sentTo}
          eyebrow={copy.eyebrow}
          title="Enter your sign-in code"
          footnote="The code works once and expires in a few minutes. Request a new one any time."
          submitLabel="Sign in"
          descriptionPrefix="If you have an account, a 6-digit code has been sent to "
          resendNotice="If you have an account, a new code has been sent."
          onResend={() => sendSignInCode(sentTo)}
          onVerify={async (code) => {
            await checkCurrentApplication();
            const { data, error: verificationError } = await createClient().auth.verifyOtp({
              type: 'email',
              email: sentTo,
              token: code,
            });
            if (
              verificationError ||
              !data.user ||
              data.user.is_anonymous ||
              !data.user.email_confirmed_at ||
              data.user.email?.toLowerCase() !== sentTo
            )
              throw new Error(
                'That code is invalid or has expired. Request another code and try again.',
              );
            setVerified(true);
            await land();
          }}
        />
        <button
          type="button"
          onClick={() => setSentTo('')}
          className="text-ink mt-5 w-full text-center text-sm font-bold underline underline-offset-4"
        >
          Use a different email
        </button>
      </>
    );

  return (
    <Card className="p-7 sm:p-8">
      <p className="text-gold-text text-center text-sm font-extrabold uppercase tracking-[0.16em]">
        {copy.eyebrow}
      </p>
      <h1 className="text-ink mt-1 text-center text-2xl font-extrabold">Sign in with email</h1>
      <p className="text-muted mt-2 text-center text-sm leading-6">
        We’ll email you a 6-digit code. No password needed, so this works even if you never set one.
      </p>
      <form onSubmit={submit} className="mt-6">
        <Input
          id="email-code-sign-in-email"
          name="email"
          label="Email"
          type="email"
          autoComplete="email"
          required
          value={email}
          onChange={(event) => setEmail(event.target.value)}
        />
        {error ? (
          <p role="alert" className="text-danger mt-3 text-sm">
            {error}
          </p>
        ) : null}
        <Button
          type="submit"
          variant="gold"
          size="lg"
          block
          loading={pending}
          loadingText="Sending…"
          className="mt-5"
        >
          Send code
        </Button>
      </form>
      <p className="mt-5 text-center text-sm">
        <Link
          prefetch={false}
          href={signInHref(portal, { next })}
          className="text-ink font-bold underline underline-offset-4"
        >
          Sign in with a password
        </Link>
      </p>
    </Card>
  );
}
