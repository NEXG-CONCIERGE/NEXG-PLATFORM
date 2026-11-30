'use client';

import { useEffect, useRef, useState, type ReactNode } from 'react';
import { useRouter } from 'next/navigation';
import { getCaptchaToken } from '@nexg/ui';
import { ConnectedApplication } from '@/components/onboarding/connected-application';
import { createClient } from '@/lib/supabase/client';

const TURNSTILE_SCRIPT = 'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit';

/**
 * Starts the Supabase anonymous session used to own a public draft.
 *
 * A brand-new anonymous session has no business, workspace or draft yet, so
 * the form opens right here instead of reloading the page to ask the server
 * what it already knows. Only an existing browser session, which may own a
 * draft, still goes back to the server.
 */
export function ApplicationSessionBootstrap({
  emailOtpEnabled = false,
  prefill,
  children,
}: {
  emailOtpEnabled?: boolean;
  prefill?: Record<string, unknown>;
  /* Shown under the waiting message, e.g. the demo link. */
  children?: ReactNode;
} = {}) {
  const router = useRouter();
  const pending = useRef<Promise<string | null> | null>(null);
  const [message, setMessage] = useState('Preparing your secure registration…');
  const [actorId, setActorId] = useState<string | null>(null);

  async function start() {
    const client = createClient();
    try {
      const current = await client.auth.getSession();
      if (current.data.session) {
        router.refresh();
        return;
      }
      if (!pending.current) {
        pending.current = getCaptchaToken()
          .then((captchaToken) => client.auth.signInAnonymously({ options: { captchaToken } }))
          .then(({ data, error }) => {
            if (error) throw error;
            return data.user?.id ?? null;
          });
      }
      const id = await pending.current;
      if (id) setActorId(id);
      else router.refresh();
    } catch {
      pending.current = null;
      setMessage('We could not start a secure registration session. Please try again.');
    }
  }

  // Runs once on mount; the ref keeps the latest `start` without re-running.
  const startOnMount = useRef(start);
  startOnMount.current = start;
  useEffect(() => {
    void startOnMount.current();
  }, []);

  if (actorId)
    return (
      <ConnectedApplication
        actorId={actorId}
        anonymousSession
        emailOtpEnabled={emailOtpEnabled}
        {...(prefill ? { prefill } : {})}
      />
    );

  return (
    <main className="mx-auto max-w-xl p-6">
      <h2 className="text-2xl font-extrabold">Merchant onboarding</h2>
      <p className="mt-3">Start with the short form. You can secure your account from Home.</p>
      <section className="border-border bg-surface mt-5 rounded-xl border p-6" aria-live="polite">
        {/* Fetched while the page's scripts load, not after: the check runs first. */}
        <link rel="preconnect" href="https://challenges.cloudflare.com" />
        <link rel="preload" as="script" href={TURNSTILE_SCRIPT} />
        <p>{message}</p>
        {message.startsWith('We could not') ? (
          <button
            type="button"
            onClick={() => {
              setMessage('Preparing your secure registration…');
              void start();
            }}
            className="bg-gold text-ink mt-4 rounded-lg px-4 py-3 font-bold"
          >
            Try again
          </button>
        ) : null}
      </section>
      {children}
    </main>
  );
}
