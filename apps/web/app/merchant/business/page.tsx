import Link from 'next/link';

import { loadSetupLocations } from '@/app/merchant/location-setup-actions';
import { loadSetupDocuments } from '@/app/merchant/setup-documents-actions';
import type { AgreementDetailsRecord } from '@/components/merchant/agreement-details';
import {
  AgreementPanel,
  type AgreementStatus,
  type SignedAgreementCopy,
} from '@/components/merchant/agreement-panel';
import { AddBranch } from '@/components/merchant/branch-client';
import { DpaPanel, type DpaRecord } from '@/components/merchant/dpa-panel';
import { OnboardingDetailsPanel } from '@/components/merchant/onboarding-details-panel';
import {
  BusinessDocumentTools,
  BusinessLocationTools,
} from '@/components/merchant/business/live-tools';
import {
  category,
  type Business,
  type BusinessDocument,
  type Section,
} from '@/components/merchant/business/model';
import { BusinessWorkspace } from '@/components/merchant/business/workspace';
import { ADD_BUSINESS_HREF } from '@/components/merchant/workspace/add-business';
import { InviteMember, MemberActions } from '@/components/merchant/team-client';
import { loadApplicationView } from '@/lib/merchant-application-load';
import { requireMerchant } from '@/lib/partner';
import { parseOnboardingDetails } from '@nexg/contracts/merchant-onboarding-details';
import { createClient } from '@/lib/supabase/server';

export const metadata = { title: 'Business' };
export const dynamic = 'force-dynamic';

export default async function BusinessPage({ searchParams }: { searchParams?: { tab?: Section } }) {
  const me = await requireMerchant();
  const db = createClient();
  const mayManageSetup = me.access.setup && me.access.state !== 'legacy';
  const mayManageDocuments = mayManageSetup || me.access.state === 'legacy';

  const [
    profile,
    taxonomy,
    branches,
    members,
    reviews,
    application,
    evidence,
    locationDetails,
    agreement,
    agreementDetails,
    agreementCopies,
    dpa,
    onboarding,
  ] = await Promise.all([
    db
      .from('merchant_home_v')
      .select('name, status, contact_email, contact_phone')
      .eq('merchant_id', me.id)
      .maybeSingle(),
    db.from('merchant').select('*').eq('id', me.id).maybeSingle(),
    db
      .from('merchant_branch')
      .select('id, name, address_text, closed_at, paused_at')
      .eq('merchant_id', me.id)
      .is('deleted_at', null)
      .order('sort'),
    db
      .from('merchant_member_v')
      .select(
        'user_id, invite_id, first_name, email, invite_contact, role, branches, status, caps, created_at',
      )
      .eq('merchant_id', me.id)
      .order('created_at'),
    db
      .from('merchant_rating_v')
      .select(
        'id, branch_id, guest_first_name, stars, comment, reply_body, reply_status, created_at',
      )
      .eq('merchant_id', me.id)
      .order('created_at', { ascending: false })
      .limit(100),
    mayManageSetup
      ? loadApplicationView(db, me.id, { includePayout: false }).catch(() => null)
      : null,
    mayManageDocuments ? loadSetupDocuments() : null,
    mayManageSetup ? loadSetupLocations() : null,
    // The merchant agreement and, once NexG has signed it, the signed copy.
    db.rpc('rpc_merchant_agreement_status', { p_merchant_id: me.id }),
    db.rpc('rpc_merchant_agreement_details_read', { p_merchant_id: me.id }),
    db.rpc('rpc_merchant_agreement_signed_list', { p_merchant_id: me.id }),
    // The Data Processing Agreement; null until 20270327000100 runs.
    db.rpc('rpc_merchant_dpa_read', { p_merchant_id: me.id }),
    // Licence and permit details stay editable after go-live (renewed expiry dates).
    mayManageSetup ? db.rpc('rpc_merchant_onboarding_read', { p_merchant_id: me.id }) : null,
  ]);

  if (profile.error || !profile.data?.name || branches.error || members.error || reviews.error) {
    return (
      <div className="p-8" role="alert">
        <h1 className="text-2xl font-bold">Business</h1>
        <p className="mt-2">Your business records could not be loaded. Refresh to try again.</p>
      </div>
    );
  }

  const record = application?.record;
  const activityIds =
    record?.payload.subcategories ??
    (taxonomy.data?.subcategory ? [taxonomy.data.subcategory] : []);
  const locationById = new Map(
    locationDetails?.ok ? locationDetails.locations.map((row) => [row.id, row]) : [],
  );
  const activities = activityIds.flatMap((id) => {
    const definition = category(id);
    if (!definition) return [];
    return [
      {
        id,
        profileId: id,
        name: definition.name,
        model: definition.defaultModel,
        methods: [],
        locationIds: (branches.data ?? []).flatMap((branch) =>
          locationById.get(branch.id)?.activityIds.includes(id) ? [branch.id] : [],
        ),
        coverage: '',
        resourceCount: 0,
        bookingEnabled: false,
        driver: false,
        source: 'NEXG' as const,
        answers: record?.payload.answersBySubcategory[id] ?? {},
        commitments: 0,
        enabled: false,
      },
    ];
  });
  const locations: Business['locations'] = (branches.data ?? []).map((branch) => {
    const details = locationById.get(branch.id);
    return {
      id: branch.id,
      name: branch.name ?? 'Unnamed location',
      type: details?.type ?? 'physical',
      address: branch.address_text ?? '',
      contact: details?.contact ?? '',
      activityIds: details?.activityIds ?? [],
      commitments: 0,
      coverage: '',
      published: false,
      liveStatus: branch.closed_at ? 'Closed' : branch.paused_at ? 'Paused' : 'On file',
    };
  });
  const team: Business['members'] = (members.data ?? []).flatMap((member) => {
    const id = member.user_id ?? member.invite_id;
    const role =
      member.role === 'owner'
        ? 'Owner'
        : member.role === 'manager'
          ? 'Manager'
          : member.role === 'cashier'
            ? 'Cashier'
            : null;
    if (!id || !role || (member.status !== 'active' && member.status !== 'pending')) return [];
    return [
      {
        id,
        name: member.first_name ?? member.invite_contact ?? member.email ?? 'Team member',
        email: member.email ?? member.invite_contact ?? '',
        role,
        locationIds: member.branches ?? [],
        state: member.status === 'active' ? 'Active' : 'Invitation pending',
        resource: '',
        activityId: '',
      },
    ];
  });
  const documents: BusinessDocument[] = evidence?.ok
    ? evidence.requirements.map((requirement) => {
        const files = evidence.onFile.filter((item) => item.requirement_id === requirement.id);
        const latest = (requirement.kind === 'national_id' ? ['front', 'back'] : [null]).map(
          (side) =>
            files
              .filter((file) => file.side === side)
              .sort((a, b) => b.created_at.localeCompare(a.created_at))[0],
        );
        const verified = latest.every((item) => item?.status === 'verified');
        const uploaded = latest.every(
          (item) => item?.status === 'verified' || item?.status === 'uploaded',
        );
        const expired = latest.some((item) => item?.status === 'expired');
        const rejected = latest.find((item) => item?.status === 'rejected');
        return {
          id: requirement.id,
          name: requirement.label,
          scope: 'Business',
          optional: !requirement.essential,
          current: verified
            ? 'Verified'
            : expired
              ? 'Expired'
              : uploaded
                ? 'Review pending'
                : 'Needed',
          version: 0,
          replacement: rejected ? 'Changes requested' : 'None',
          reason: rejected?.rejection_reason ?? '',
          filename: '',
          size: 0,
          expires: files.find((item) => item.expires_at)?.expires_at ?? '',
          note: evidence.asked.find((item) => item.requirement_id === requirement.id)?.note ?? '',
        };
      })
    : [];
  const feedback: Business['reviews'] = (reviews.data ?? []).flatMap((review) => {
    if (!review.id || !review.stars) return [];
    return [
      {
        id: review.id,
        name: review.guest_first_name ?? 'Customer',
        rating: review.stars,
        locationId: review.branch_id ?? '',
        at: review.created_at ?? '',
        text: review.comment ?? '',
        reply: review.reply_status === 'published' ? (review.reply_body ?? '') : '',
        draft: '',
        reported: false,
      },
    ];
  });
  /* logo_path and short_description are newer than the generated types, hence the loose read. */
  const merchantRow = (taxonomy.data ?? {}) as {
    logo_path?: string | null;
    cover_photo_path?: string | null;
    short_description?: string | null;
  };
  const brand = { logo: merchantRow.logo_path ?? '', cover: merchantRow.cover_photo_path ?? '' };
  const myRole = (members.data ?? []).find((member) => member.user_id === me.userId)?.role;
  const mayChangeBrand = myRole === 'owner' || myRole === 'manager';
  const data: Business = {
    schema: 1,
    profileId: activityIds[0] ?? '',
    revision: record?.revision ?? 1,
    accountStatus: ['paused', 'suspended'].includes(profile.data.status ?? '')
      ? 'Paused'
      : me.access.state === 'changes_requested'
        ? 'Changes requested'
        : 'Approved',
    profile: {
      name: profile.data.name,
      description: merchantRow.short_description ?? '',
      email: profile.data.contact_email ?? '',
      contact: profile.data.contact_phone ?? '',
      logo: brand.logo,
      cover: brand.cover,
    },
    activities,
    locations,
    members: team,
    documents,
    reviews: feedback,
    requests: [],
    history: [],
  };

  const manage = 'text-gold-text text-sm font-bold underline';
  const branchChoices = locations.map(({ id, name }) => ({ id, name }));
  const memberTools = Object.fromEntries(
    (members.data ?? []).flatMap((member) => {
      const id = member.user_id ?? member.invite_id;
      if (!id || !member.role || !member.status || !member.created_at) return [];
      const caps =
        member.caps && typeof member.caps === 'object' && !Array.isArray(member.caps)
          ? Object.fromEntries(
              Object.entries(member.caps).filter(
                (entry): entry is [string, boolean] => typeof entry[1] === 'boolean',
              ),
            )
          : null;
      return [
        [
          id,
          <MemberActions
            key={id}
            merchantId={me.id}
            branches={branchChoices}
            member={{
              ...member,
              role: member.role,
              status: member.status,
              created_at: member.created_at,
              caps,
            }}
          />,
        ],
      ];
    }),
  );
  return (
    <BusinessWorkspace
      initialTab={searchParams?.tab}
      liveData={data}
      liveMemberTools={memberTools}
      liveDocuments={evidence?.ok ? evidence : null}
      liveBrand={mayChangeBrand ? { merchantId: me.id } : null}
      liveTools={{
        profile:
          record || !me.isAnonymous ? (
            <div className="flex flex-wrap gap-4">
              {record ? (
                <Link
                  className={manage}
                  href={`/merchants/register?merchantId=${record.merchant_id}`}
                >
                  Review registration details
                </Link>
              ) : null}
              {/* Another, separate business under this sign-in. A new location of
                  this one is a branch, under Locations. */}
              {!me.isAnonymous ? (
                <Link className={manage} href={ADD_BUSINESS_HREF} prefetch={false}>
                  Add business
                </Link>
              ) : null}
            </div>
          ) : undefined,
        activities: (
          <div className="flex flex-wrap gap-4">
            <Link className={manage} href="/merchant/offerings">
              Manage offerings
            </Link>
            <Link className={manage} href="/merchant/availability">
              Manage availability
            </Link>
            {mayManageSetup && !record ? (
              <p>Saved activities could not be loaded. Refresh to try again.</p>
            ) : null}
          </div>
        ),
        locations: mayManageSetup ? (
          <BusinessLocationTools activities={activities.map(({ id, name }) => ({ id, name }))} />
        ) : me.access.state === 'legacy' ? (
          <AddBranch merchantId={me.id} />
        ) : (
          // Saving a branch needs setup access, which only the application owner has.
          <p className="text-sm">The application owner manages locations.</p>
        ),
        team: <InviteMember merchantId={me.id} branches={branchChoices} />,
        documents: (
          <>
            {onboarding && !onboarding.error && onboarding.data ? (
              <div id="onboarding-details" className="mb-4 scroll-mt-20">
                <OnboardingDetailsPanel
                  merchantId={me.id}
                  details={parseOnboardingDetails(onboarding.data)}
                />
              </div>
            ) : null}
            <div className="mb-4">
              <AgreementPanel
                merchantId={me.id}
                status={(agreement.data as unknown as AgreementStatus | null) ?? null}
                details={
                  mayManageSetup
                    ? ((agreementDetails.data as unknown as AgreementDetailsRecord | null) ?? null)
                    : null
                }
                signed={(agreementCopies.data as unknown as SignedAgreementCopy[] | null) ?? null}
              />
            </div>
            <div id="dpa" className="mb-4 scroll-mt-20">
              <DpaPanel
                merchantId={me.id}
                record={(dpa.data as unknown as DpaRecord | null) ?? null}
                legalName={
                  (agreementDetails.data as unknown as AgreementDetailsRecord | null)?.details
                    ?.legal_name ?? null
                }
              />
            </div>
            {mayManageDocuments ? (
              <>
                {evidence && !evidence.ok && <p role="alert">{evidence.message}</p>}
                <BusinessDocumentTools />
              </>
            ) : (
              <p className="text-sm">The application owner manages document evidence.</p>
            )}
          </>
        ),
      }}
    />
  );
}
