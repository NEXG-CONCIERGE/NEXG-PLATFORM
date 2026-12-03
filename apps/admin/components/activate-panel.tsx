'use client';

import { Button, Card, Input, useToast } from '@nexg/ui';
import { useRouter } from 'next/navigation';
import * as React from 'react';

import { approvalBlockers, SIGNED_BY_APPROVAL, type OpenItem } from '@/lib/merchant-final-step';

/**
 * The last step of onboarding: activate a rider, or take a merchant live.
 *
 * The button stays enabled even when documents are outstanding. The RPC is
 * the authority on whether this is allowed — it counts the same requirements
 * server-side and refuses with a reason — and a greyed-out button would leave
 * a reviewer guessing which of six documents is holding things up. Pressing
 * it gets them the actual answer.
 */
export function ActivatePanel({
  kind,
  disabled,
  outstanding,
  currentStatus,
  openItems,
  onActivate,
}: {
  kind: 'rider' | 'merchant';
  disabled: boolean;
  outstanding: number;
  currentStatus: string;
  /** What the merchant (or NexG) still has to do before going live (rpc_merchant_setup_todo). */
  openItems?: OpenItem[] | null;
  onActivate: (reason: string) => Promise<{ ok: boolean; message: string }>;
}) {
  const { toast } = useToast();
  const router = useRouter();
  const [reason, setReason] = React.useState('');
  const [pending, setPending] = React.useState(false);

  const verb = kind === 'rider' ? 'Activate rider' : 'Sign and approve';
  const done = kind === 'rider' ? 'active' : 'live';

  const run = async () => {
    setPending(true);
    const result = await onActivate(reason);
    setPending(false);

    toast({
      title: result.ok ? 'Done' : 'Not yet',
      description: result.message,
      tone: result.ok ? 'success' : 'danger',
    });

    if (result.ok) {
      setReason('');
      router.refresh();
    }
  };

  if (disabled) {
    return (
      <Card tone="muted" className="p-5">
        <h2 className="text-sm font-extrabold uppercase tracking-wide">Onboarding</h2>
        <p className="text-muted mt-2 text-sm font-semibold">
          {kind === 'merchant'
            ? 'Already live. Order taking and Discovery are under Status & controls; deactivating is under Merchant access.'
            : `Already ${done}. Suspending or offboarding happens from the directory.`}
        </p>
      </Card>
    );
  }

  return (
    <Card className="p-5">
      <h2 className="text-sm font-extrabold uppercase tracking-wide">Onboarding</h2>
      {kind === 'merchant' && openItems ? (
        <MerchantChecklist items={openItems} />
      ) : (
        <p className="text-muted mt-2 text-sm font-semibold leading-[1.7]">
          {outstanding === 0
            ? 'Everything required is verified. This is the last step.'
            : `${outstanding} required ${outstanding === 1 ? 'document is' : 'documents are'} not verified yet. ${verb} will tell you exactly which.`}
        </p>
      )}
      {kind !== 'merchant' && openItems && openItems.length > 0 ? (
        <div className="mt-3">
          <p className="text-sm font-bold">Still open before going live</p>
          <ul className="text-muted mt-1 list-disc pl-5 text-sm font-semibold leading-[1.7]">
            {openItems.map((item) => (
              <li key={item.label}>
                {item.label}
                {item.count ? ` (${item.count})` : ''}
                {item.who === 'nexg' ? ' · NexG' : ' · merchant, in their dashboard'}
              </li>
            ))}
          </ul>
        </div>
      ) : null}

      <div className="mt-4">
        <Input
          id="activate_reason"
          label="Note (optional)"
          hint="Goes into the audit trail with your name."
          placeholder="Documents checked against the originals."
          value={reason}
          onChange={(event) => setReason(event.target.value)}
        />
      </div>

      <Button
        block
        className="mt-4"
        loading={pending}
        loadingText="Working…"
        disabled={kind === 'merchant' && !!openItems && approvalBlockers(openItems).length > 0}
        onClick={run}
      >
        {verb}
      </Button>

      <p className="text-muted-light mt-3 text-xs font-semibold">
        Current status: <span className="font-bold">{currentStatus}</span>
      </p>
    </Card>
  );
}

/**
 * Merchant onboarding (owner, 3 Dec 2026): the merchant does everything in
 * its portal, NexG checks the documents, then staff sign the agreement and
 * the DPA and approve, which takes the business live. One list, in that order.
 */
function MerchantChecklist({ items }: { items: OpenItem[] }) {
  const merchant = items.filter((item) => item.who === 'merchant');
  const checks = items.filter(
    (item) => item.who !== 'merchant' && !SIGNED_BY_APPROVAL.has(item.key ?? ''),
  );
  const signs = items.filter((item) => SIGNED_BY_APPROVAL.has(item.key ?? ''));
  const ready = merchant.length === 0 && checks.length === 0;
  const line = (item: OpenItem) => `${item.label}${item.count ? ` (${item.count})` : ''}`;
  return (
    <div className="mt-2 space-y-3 text-sm font-semibold leading-[1.7]">
      <Step
        done={merchant.length === 0}
        title="1. The merchant finishes setting up in their portal"
        open={merchant.map(line)}
      />
      <Step
        done={checks.length === 0}
        title="2. NexG checks the documents (Documents, on this page)"
        open={checks.map(line)}
      />
      <Step
        done={signs.length === 0}
        title="3. Sign the merchant agreement and the DPA"
        open={signs.map(line)}
        note={signs.length ? 'Sign and approve signs whatever is not signed yet.' : undefined}
      />
      <p className={ready ? 'font-bold' : 'text-muted'}>
        4. Approve: the business goes live at once, and the owner gets the congratulations email
        with the signed copies.
      </p>
      {!ready ? (
        <p className="text-muted-light text-xs">
          Sign and approve opens once steps 1 and 2 are done.
        </p>
      ) : null}
    </div>
  );
}

function Step({
  done,
  title,
  open,
  note,
}: {
  done: boolean;
  title: string;
  open: string[];
  note?: string | undefined;
}) {
  return (
    <div>
      <p className={done ? 'text-muted' : 'font-bold'}>
        {title} {done ? <span className="text-success">· done</span> : null}
      </p>
      {!done && open.length ? (
        <ul className="text-muted list-disc pl-5">
          {open.map((label) => (
            <li key={label}>{label}</li>
          ))}
        </ul>
      ) : null}
      {note ? <p className="text-muted-light text-xs">{note}</p> : null}
    </div>
  );
}
