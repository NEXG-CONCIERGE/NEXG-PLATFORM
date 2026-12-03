import type { Metadata } from 'next';
import { unstable_noStore as noStore } from 'next/cache';

import { ConsoleHeader } from '@/components/console-header';
import { ConsoleShell } from '@/components/console-shell';
import { ApplicationReviewActor } from '@/components/merchants/application-review-actor';
import {
  ApplicationReviewQueue,
  ApplicationReviewUnavailable,
} from '@/components/merchants/application-review-view';
import { MerchantTabs } from '@/components/merchants/shell';
import { loadMerchantApplicationQueue, ReviewSourceError } from '@/lib/merchant-application-review';
import type { ApplicationReviewQueueQuery } from '@/lib/merchant-application-review-contracts';
import { requireModule, requireStaff } from '@/lib/staff';
import { createClient } from '@/lib/supabase/server';

export const metadata: Metadata = { title: 'Merchant applications' };
export const dynamic = 'force-dynamic';
export const revalidate = 0;

export default async function MerchantApplicationsPage({
  searchParams,
}: {
  searchParams?: { cursor?: string; state?: string };
}) {
  noStore();
  const staff = await requireStaff();
  requireModule(staff, 'merchants');
  let source: Awaited<ReturnType<typeof loadMerchantApplicationQueue>>;
  try {
    source = await loadMerchantApplicationQueue({
      cursor: searchParams?.cursor,
      state: searchParams?.state as ApplicationReviewQueueQuery['state'],
    });
  } catch (error) {
    return (
      <ConsoleShell staff={staff} current="/merchants">
        <ConsoleHeader title="Merchant applications" breadcrumb="Merchants / Applications" />
        <main className="px-4 py-6 sm:px-8">
          <MerchantTabs current="applications" />
          <p className="text-muted mb-4 mt-4 max-w-3xl text-sm font-semibold leading-[1.7]">
            A sent registration now opens the merchant&rsquo;s workspace straight away, so new
            applications no longer wait here. The merchant finishes setting up in their portal;
            staff then check the documents and press <strong>Sign and approve</strong> on the
            merchant record (or in Verification), which signs the agreement and the DPA and takes
            the business live.
          </p>
          <ApplicationReviewUnavailable
            status={error instanceof ReviewSourceError ? error.status : 503}
          />
        </main>
      </ConsoleShell>
    );
  }
  /* Deleted merchants live in Merchants › Deleted, not in the review queue. */
  const ids = source.items.map((item) => item.merchantId);
  if (ids.length) {
    const { data: gone } = await createClient()
      .from('merchant')
      .select('id')
      .in('id', ids)
      .not('deleted_at', 'is', null);
    const deleted = new Set(((gone as { id: string }[] | null) ?? []).map((row) => row.id));
    if (deleted.size)
      source = { ...source, items: source.items.filter((item) => !deleted.has(item.merchantId)) };
  }
  return (
    <ApplicationReviewActor key={source.actorId} actorId={source.actorId}>
      <ConsoleShell staff={staff} current="/merchants">
        <ConsoleHeader
          title="Merchant applications"
          breadcrumb="Managed registration / Staff review"
        />
        <main className="px-4 py-6 sm:px-8">
          <MerchantTabs current="applications" />
          <ApplicationReviewQueue
            items={source.items}
            nextCursor={source.nextCursor}
            state={searchParams?.state ?? 'pending'}
          />
        </main>
      </ConsoleShell>
    </ApplicationReviewActor>
  );
}
