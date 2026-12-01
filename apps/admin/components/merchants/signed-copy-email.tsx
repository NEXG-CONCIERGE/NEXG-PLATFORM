'use client';

import { useRouter } from 'next/navigation';
import { useState, useTransition } from 'react';

import { resendSignedCopyEmail } from '@/app/merchants/agreement-actions';
import {
  signedCopyEmailGood,
  signedCopyEmailLine,
  type SignedCopyDocument,
  type SignedCopyEmail,
} from '@/lib/merchant-signed-copy-email';

/**
 * Under a signed copy: whether the merchant was emailed it, for safe keeping
 * (20270369000100), and Send again when it did not go.
 */
export function SignedCopyEmailStatus({
  merchantId,
  document,
  email,
}: {
  merchantId: string;
  document: SignedCopyDocument;
  email: SignedCopyEmail | null;
}) {
  const router = useRouter();
  const [pending, start] = useTransition();
  const [result, setResult] = useState<{ ok: boolean; message: string } | null>(null);
  if (!email) return null;
  return (
    <div className="border-border mt-3 border-t pt-3">
      <p className="text-ink text-[0.8125rem] font-bold">Copy emailed to the merchant</p>
      <p
        className={`mt-1 text-[0.8125rem] font-semibold ${
          signedCopyEmailGood(email) ? 'text-muted' : 'text-warning'
        }`}
      >
        {signedCopyEmailLine(email)}
      </p>
      {email.can_resend ? (
        <div className="mt-2">
          <button
            type="button"
            disabled={pending}
            onClick={() =>
              start(async () => {
                setResult(await resendSignedCopyEmail(merchantId, document));
                router.refresh();
              })
            }
            className="border-border bg-surface text-ink inline-flex min-h-11 items-center rounded-lg border px-4 text-sm font-bold disabled:opacity-50"
          >
            {pending ? 'Sending…' : email.sends > 0 ? 'Send again' : 'Email it to the merchant'}
          </button>
          {result ? (
            <p
              role={result.ok ? 'status' : 'alert'}
              className={`mt-2 text-[0.8125rem] font-bold ${result.ok ? 'text-success' : 'text-danger'}`}
            >
              {result.message}
            </p>
          ) : null}
        </div>
      ) : null}
    </div>
  );
}
