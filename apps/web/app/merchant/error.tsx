'use client';

import { Button } from '@nexg/ui';
import { useRouter } from 'next/navigation';
import { useTransition } from 'react';

/*
 * Any merchant portal page or server action that throws lands here, inside
 * the page, instead of Next's blank "Application error" screen. The digest
 * matches the line in the Vercel logs.
 */
export default function MerchantPortalError({
  error,
  reset,
}: {
  error: Error & { digest?: string };
  reset: () => void;
}) {
  const router = useRouter();
  const [pending, startTransition] = useTransition();
  return (
    <main className="mx-auto flex min-h-[60dvh] max-w-lg flex-col justify-center gap-4 px-4 py-12">
      <h1 className="text-ink text-xl font-bold">This page hit a problem</h1>
      <p className="text-muted text-sm">
        Nothing you entered was lost unless it said it was saved. Try again; if it keeps happening,
        send the developers the time and the reference below.
      </p>
      {error.digest ? (
        <p className="text-muted-light font-mono text-xs">Reference {error.digest}</p>
      ) : null}
      <div className="flex flex-wrap gap-2">
        <Button
          variant="black"
          loading={pending}
          loadingText="Trying again…"
          onClick={() =>
            startTransition(() => {
              router.refresh();
              reset();
            })
          }
        >
          Try again
        </Button>
        <Button variant="outline" onClick={() => router.push('/merchant')}>
          Back to the dashboard
        </Button>
      </div>
    </main>
  );
}
