'use client';

import { useRouter } from 'next/navigation';
import * as React from 'react';

import { useLive } from '@/components/partner/use-live';
import { pollEvery } from '@/lib/live-poll';

/**
 * Keeps the merchant's setup checklist current: an upload, or a reviewer
 * checking a document, moves the pending list without a reload. Live where
 * Realtime carries `document`, and a quiet poll while the tab is open either
 * way: every 30 seconds without Realtime, every two minutes with it, since
 * each poll renders the whole page on the server again. Renders nothing.
 */
export function DocumentsLive({ ownerId }: { ownerId: string }) {
  const router = useRouter();
  const { connected } = useLive([
    { schema: 'public', table: 'document', filter: `owner_id=eq.${ownerId}` },
  ]);
  React.useEffect(() => {
    const tick = () => {
      if (document.visibilityState === 'visible') router.refresh();
    };
    const timer = window.setInterval(tick, pollEvery(connected));
    document.addEventListener('visibilitychange', tick);
    return () => {
      window.clearInterval(timer);
      document.removeEventListener('visibilitychange', tick);
    };
  }, [router, connected]);
  return null;
}
