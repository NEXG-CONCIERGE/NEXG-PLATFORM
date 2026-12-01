import { applicationHandler } from '@/lib/merchant-application-http';
import { MerchantApplicationRecord } from '@nexg/contracts/merchant-application';
import { isBusinessId, rememberBusiness } from '@/lib/current-business';
import { createClient } from '@/lib/supabase/server';
import { cookies } from 'next/headers';
import { ownerEmailSkip } from '@/lib/business-email-owner';
import {
  PROOF_COOKIE,
  proofCovers,
  proofSecret,
  unsign,
  type EmailProof,
} from '@/lib/business-email-proof';

export const runtime = 'nodejs';
export const dynamic = 'force-dynamic';
export const revalidate = 0;

async function route(request: Request) {
  // Check the feature gate and request shape before constructing the server
  // client. A disabled endpoint must return its safe Problem Details response
  // even when the local Supabase runtime has not been configured.
  let client: ReturnType<typeof createClient> | undefined;
  let actor: Parameters<typeof ownerEmailSkip>[1] | undefined;
  const getClient = () => (client ??= createClient());
  const rpc = async (name: string, args: Record<string, unknown>, signal: AbortSignal) => {
    const activeClient = getClient();
    const invoke = activeClient.rpc as unknown as (
      functionName: string,
      functionArgs: Record<string, unknown>,
    ) => {
      abortSignal(abortSignal: AbortSignal): PromiseLike<{
        data: unknown;
        error: null | { code?: string; message?: string; hint?: string };
      }>;
    };
    const result = await invoke.call(activeClient, name, args).abortSignal(signal);
    // A business this account just started or submitted becomes its current one,
    // so an owner adding a second business lands in that business afterwards.
    const started = (result.data as { merchant_id?: unknown } | null)?.merchant_id;
    if (
      !result.error &&
      (name === 'rpc_merchant_application_start' || name === 'rpc_merchant_application_submit') &&
      isBusinessId(started)
    )
      rememberBusiness(started.toLowerCase());
    return result;
  };
  return applicationHandler({
    enabled: process.env.MERCHANT_ONBOARDING_V1_ENABLED !== 'false',
    emailVerificationRequired: process.env.MERCHANT_EMAIL_OTP_ENABLED !== 'false',
    authenticate: async () => {
      const { data, error } = await getClient().auth.getUser();
      if (!error && data.user) actor = data.user;
      return {
        authenticated: !error && !!data.user,
        anonymous: !error && data.user?.is_anonymous === true,
        email: !error ? data.user?.email : null,
        emailConfirmed: !error && !!data.user?.email_confirmed_at,
      };
    },
    verifyApplicationEmail: async (merchantId, email, signal) => {
      const result = await rpc(
        'rpc_merchant_application_read',
        { p_merchant_id: merchantId },
        signal,
      );
      if (result.error) throw new Error('The saved application email could not be checked.');
      const application = MerchantApplicationRecord.safeParse(result.data);
      if (!application.success)
        throw new Error('The saved application contract could not be checked.');
      const saved = application.data.payload.business.email.trim().toLowerCase();
      if (saved === email.trim().toLowerCase()) return true;
      /* An owner with a live business may give a new business a different
         contact email, proved by NexG's own code (business-email-actions). */
      const secret = proofSecret();
      if (!secret || !actor) return false;
      const proof = unsign<EmailProof>(secret, 'proof', cookies().get(PROOF_COOKIE)?.value);
      if (!proofCovers(proof, actor.id, saved, Date.now())) return false;
      return ownerEmailSkip(getClient(), actor, merchantId);
    },
    rpc,
  })(request);
}
export { route as GET, route as POST };
