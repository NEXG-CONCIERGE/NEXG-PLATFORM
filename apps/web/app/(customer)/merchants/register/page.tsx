import { notFound, redirect } from 'next/navigation';
import { MerchantApplicationRecord } from '@nexg/contracts/merchant-application';
import { ConnectedApplication } from '@/components/onboarding/connected-application';
import { createClient } from '@/lib/supabase/server';
import { isBusinessId, resolveCurrentBusiness } from '@/lib/current-business';
import { loadApplicationView } from '@/lib/merchant-application-load';
import { ownerEmailProps } from '@/lib/business-email-owner-props';
import { OnboardingDemoEntry } from '@/components/onboarding/demo-entry';
import { ApplicationSessionBootstrap } from '@/components/onboarding/application-session-bootstrap';
import { MerchantRegistrationPage } from '@/components/onboarding/merchant-registration-page';

export const dynamic = 'force-dynamic';
export const revalidate = 0;
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
export default async function Registration({
  searchParams,
}: {
  searchParams: {
    merchantId?: string;
    operationId?: string;
    /* From the register card on /merchants, carried through /merchants/apply. */
    trading_name?: string;
    contact_name?: string;
    phone?: string;
    email?: string;
    category?: string;
    town?: string;
    /* Add business: a signed-in owner starting another business. */
    add?: string;
  };
}) {
  if (process.env.MERCHANT_ONBOARDING_V1_ENABLED === 'false')
    return (
      <MerchantRegistrationPage>
        <main className="mx-auto max-w-xl p-6">
          <h2 className="text-2xl font-extrabold">Merchant onboarding</h2>
          <p className="mt-3">
            Real registration is temporarily unavailable. You can still explore the demo.
          </p>
          <OnboardingDemoEntry />
        </main>
      </MerchantRegistrationPage>
    );
  const client = createClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user)
    return (
      <MerchantRegistrationPage>
        <ApplicationSessionBootstrap
          emailOtpEnabled={process.env.MERCHANT_EMAIL_OTP_ENABLED !== 'false'}
          {...(prefillFrom(searchParams) ? { prefill: prefillFrom(searchParams) } : {})}
        >
          <OnboardingDemoEntry />
        </ApplicationSessionBootstrap>
      </MerchantRegistrationPage>
    );
  const adding = searchParams.add === '1' && !data.user.is_anonymous;
  let ownerContact: ReturnType<typeof prefillFrom> | undefined;
  if (!searchParams.merchantId && !searchParams.operationId) {
    const existing = await client.rpc('fn_partner_home');
    if (existing.error)
      return (
        <MerchantRegistrationPage>
          <main className="mx-auto max-w-xl p-6">
            <h2>We could not check your saved workspace</h2>
            <p>
              Refresh before starting another registration. Your existing records have not changed.
            </p>
            <OnboardingDemoEntry />
          </main>
        </MerchantRegistrationPage>
      );
    const home = existing.data as { kind?: string; id?: string } | null;
    if (
      !home ||
      !['guest', 'merchant', 'rider', 'host', 'staff'].includes(home.kind ?? '') ||
      (home.kind === 'merchant' && !isBusinessId(home.id))
    )
      return (
        <MerchantRegistrationPage>
          <main className="mx-auto max-w-xl p-6">
            <h2>We could not check your saved workspace</h2>
            <p>
              Refresh before starting another registration. Your existing records have not changed.
            </p>
            <OnboardingDemoEntry />
          </main>
        </MerchantRegistrationPage>
      );
    /* A staff login registering a business would become that business's owner,
       and its email check would move the staff login onto the merchant's
       address (30 Nov 2026). Staff register merchants from a signed-out window. */
    if (home.kind === 'staff')
      return (
        <MerchantRegistrationPage>
          <main className="mx-auto max-w-xl p-6">
            <h2 className="text-2xl font-extrabold">Signed in with a staff account</h2>
            <p className="mt-3">
              A business can&apos;t be registered with a NexG staff login. Sign out, or open a
              private window, and register the business with the owner&apos;s own email.
            </p>
          </main>
        </MerchantRegistrationPage>
      );
    if (home?.kind === 'merchant' && home.id) {
      if (!adding) redirect('/merchant');
      ownerContact = await ownerContactFor(client, data.user.id, home, data.user.email);
    }
  }
  let record: MerchantApplicationRecord | undefined;
  const rpc = client.rpc as unknown as (
    name: string,
    args: Record<string, unknown>,
  ) => PromiseLike<{ data: unknown; error: unknown }>;
  if (searchParams.merchantId || searchParams.operationId) {
    const id = searchParams.merchantId ?? searchParams.operationId!;
    if (!uuid.test(id)) notFound();
    const result = await rpc.call(
      client,
      searchParams.merchantId
        ? 'rpc_merchant_application_read'
        : 'rpc_merchant_application_operation_read',
      searchParams.merchantId ? { p_merchant_id: id } : { p_operation_id: id },
    );
    if (result.error)
      return (
        <MerchantRegistrationPage>
          <main className="p-6">
            <h2>We could not load your application</h2>
            <p>Your saved data has not been replaced. Refresh or contact support.</p>
          </main>
        </MerchantRegistrationPage>
      );
    if (result.data) {
      const parsed = MerchantApplicationRecord.safeParse(result.data);
      if (!parsed.success) throw new Error('Application contract could not be loaded.');
      record = parsed.data;
    }
  }
  const saved = record
    ? await loadApplicationView(client, record.merchant_id, {
        includePayout: !data.user.is_anonymous,
      })
    : undefined;
  /* An owner with a live or approved business adding another one: the email
     step is complete with their own sign-in email (business-email-owner). */
  const ownerEmail = await ownerEmailProps(client, data.user, saved?.record.merchant_id);
  const basePrefill = saved ? undefined : (ownerContact ?? prefillFrom(searchParams));
  const prefill =
    !saved && ownerEmail
      ? {
          ...(basePrefill ?? {}),
          business: { ...(basePrefill?.business ?? {}), email: ownerEmail.login },
        }
      : basePrefill;
  return (
    <MerchantRegistrationPage adding={!!ownerContact}>
      <ConnectedApplication
        key={`${data.user.id}:${saved?.record.merchant_id ?? 'new'}:${saved?.record.revision ?? 0}:${saved?.record.review.state ?? 'draft'}`}
        actorId={data.user.id}
        anonymousSession={data.user.is_anonymous}
        emailOtpEnabled={process.env.MERCHANT_EMAIL_OTP_ENABLED !== 'false'}
        initialRecord={saved?.record}
        initialPayout={saved?.payout}
        {...(ownerEmail ? { ownerEmail } : {})}
        {...(prefill ? { prefill } : {})}
      />
    </MerchantRegistrationPage>
  );
}

/**
 * What the register card on /merchants already asked, in the shape the
 * registration form starts from, so nobody types it twice. Trimmed and
 * length-capped: it arrives in the URL.
 */
function prefillFrom(params: Record<string, string | undefined>) {
  const text = (value: string | undefined, max = 120) => (value ?? '').trim().slice(0, max);
  const [firstName = '', ...rest] = text(params.contact_name).split(/\s+/).filter(Boolean);
  const business = {
    name: text(params.trading_name),
    firstName,
    lastName: rest.join(' '),
    phone: text(params.phone, 20),
    email: text(params.email, 160),
  };
  const categoryId = text(params.category, 60);
  const town = text(params.town, 60);
  if (!Object.values(business).some(Boolean) && !categoryId && !town) return undefined;
  return {
    business: Object.fromEntries(Object.entries(business).filter(([, value]) => value)),
    ...(/^[a-z_]+$/.test(categoryId) ? { categoryId } : {}),
    ...(town ? { location: { town } } : {}),
  };
}

/**
 * Add business: the owner's own name, phone and email from the business they
 * are working in, read on the server rather than carried in the URL.
 * Everything about the new business itself is asked fresh.
 */
async function ownerContactFor(
  client: ReturnType<typeof createClient>,
  userId: string,
  home: { kind?: string; id?: string },
  accountEmail?: string,
) {
  const current = await resolveCurrentBusiness(client, userId, {
    kind: home.kind ?? 'merchant',
    id: home.id,
    home: '/merchant',
  });
  if (!current.id) return undefined;
  const { data } = await client
    .from('merchant')
    .select('contact_name, contact_phone, contact_email')
    .eq('id', current.id)
    .maybeSingle();
  if (!data) return undefined;
  return prefillFrom({
    contact_name: data.contact_name ?? undefined,
    phone: data.contact_phone ?? undefined,
    email: data.contact_email ?? accountEmail ?? undefined,
  });
}
