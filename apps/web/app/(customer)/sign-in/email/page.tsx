import { notFound, redirect } from 'next/navigation';

import { EmailCodeSignIn } from '@/components/auth/email-code-sign-in';
import { isPortal, safeNext } from '@/lib/auth-portals';

export const metadata = { title: 'Sign in with email' };
export const dynamic = 'force-dynamic';

/**
 * Email-code sign-in for customers, riders and hosts (`?portal=rider`).
 * Merchants have their own address, /merchants/sign-in/email.
 */
export default function EmailCodeSignInPage({
  searchParams,
}: {
  searchParams?: { portal?: string; next?: string };
}) {
  if (process.env.MERCHANT_EMAIL_OTP_ENABLED === 'false') notFound();
  const portal = isPortal(searchParams?.portal) ? searchParams.portal : 'customer';
  if (portal === 'merchant') redirect('/merchants/sign-in/email');
  return (
    <main className="bg-bg flex min-h-dvh items-center justify-center px-4 py-10 sm:px-6">
      <div className="w-full max-w-[460px]">
        <EmailCodeSignIn portal={portal} next={safeNext(searchParams?.next)} />
      </div>
    </main>
  );
}
