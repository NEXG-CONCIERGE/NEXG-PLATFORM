/**
 * The last onboarding step (owner, 3 Dec 2026): once the merchant has done
 * everything and its documents are checked, staff sign the merchant agreement
 * and the DPA and approve, and the business goes live in the same step.
 *
 * Items come from rpc_merchant_setup_todo (fn_merchant_go_live_missing).
 */
export interface OpenItem {
  key?: string;
  label: string;
  who: string;
  count?: number;
}

/** NexG's signatures: the approve button does these itself. */
export const SIGNED_BY_APPROVAL = new Set(['agreement_signed', 'dpa_signed']);

/** What must be done before staff can approve: everything except the signatures. */
export function approvalBlockers(items: OpenItem[]): OpenItem[] {
  return items.filter((item) => !SIGNED_BY_APPROVAL.has(item.key ?? ''));
}

export function describeItems(items: OpenItem[]): string {
  return items
    .map(
      (item) =>
        `${item.label}${item.count ? ` (${item.count})` : ''}${item.who === 'merchant' ? ' (merchant)' : ''}`,
    )
    .join('; ');
}
