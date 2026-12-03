'use server';

import { revalidatePath } from 'next/cache';

import { issueSignedAgreement, issueSummary } from '@/lib/merchant-agreement-signing';
import { dpaIssueSummary, issueSignedDpa } from '@/lib/merchant-dpa-signing';
import { approvalBlockers, describeItems, type OpenItem } from '@/lib/merchant-final-step';
import { liveEmailStatus, liveEmailSummary } from '@/lib/merchant-live-email';
import { createClient } from '@/lib/supabase/server';

export interface ReviewResult {
  ok: boolean;
  message: string;
}

/* Same reasoning as the rider actions: the RPCs hold the rules and write the
 * audit event in the same transaction, so nothing here writes a table directly. */

export async function verifyDocument(
  documentId: string,
  merchantId: string,
): Promise<ReviewResult> {
  const supabase = createClient();
  const { error } = await supabase.rpc('rpc_document_verify', { p_document_id: documentId });
  if (error) return { ok: false, message: error.message };

  revalidatePath(`/merchants/${merchantId}`);
  return { ok: true, message: 'Verified.' };
}

export async function rejectDocument(
  documentId: string,
  merchantId: string,
  reason: string,
): Promise<ReviewResult> {
  if (!reason.trim()) {
    return { ok: false, message: 'Say what is wrong with it — the merchant sees this.' };
  }

  const supabase = createClient();
  const { error } = await supabase.rpc('rpc_document_reject', {
    p_document_id: documentId,
    p_reason: reason.trim(),
  });
  if (error) return { ok: false, message: error.message };

  revalidatePath(`/merchants/${merchantId}`);
  return { ok: true, message: 'Rejected. The merchant can upload a replacement.' };
}

/**
 * The last onboarding step (owner, 3 Dec 2026): sign and approve. Once the
 * merchant has done everything and its documents are checked, this signs the
 * merchant agreement and the DPA (when not signed yet) and approves the
 * business, which takes it live. rpc_merchant_go_live refuses while anything
 * is open, the signatures included (20270387000100), so nothing goes live
 * unsigned. Going live queues the congratulations email with the signed
 * agreement, and the signed DPA goes out in its own email.
 */
export async function goLive(merchantId: string, reason: string): Promise<ReviewResult> {
  const supabase = createClient();

  const { data: todo, error: todoError } = await supabase.rpc('rpc_merchant_setup_todo', {
    p_merchant_id: merchantId,
  });
  if (todoError) return { ok: false, message: todoError.message };
  const items = ((todo as { items?: OpenItem[] } | null)?.items ?? []) as OpenItem[];
  const blockers = approvalBlockers(items);
  if (blockers.length)
    return {
      ok: false,
      message: `Not ready to approve yet. Still open: ${describeItems(blockers)}.`,
    };

  const notes: string[] = [];
  const stop = (why: string) => ({
    ok: false,
    message: [...notes, why, 'Nothing was approved.'].join(' '),
  });
  if (items.some((item) => item.key === 'agreement_signed')) {
    try {
      const result = await issueSignedAgreement(supabase, merchantId);
      if (result.status !== 'issued' && result.status !== 'signed')
        return stop(issueSummary(result));
      notes.push(issueSummary(result));
    } catch {
      return stop('The merchant agreement could not be signed. Try again.');
    }
  }
  if (items.some((item) => item.key === 'dpa_signed')) {
    try {
      const result = await issueSignedDpa(supabase, merchantId);
      if (result.status !== 'issued' && result.status !== 'signed')
        return stop(dpaIssueSummary(result));
      notes.push(dpaIssueSummary(result));
    } catch {
      return stop('The data processing agreement could not be signed. Try again.');
    }
  }

  const { error } = await supabase.rpc('rpc_merchant_go_live', {
    p_merchant_id: merchantId,
    ...(reason.trim() ? { p_reason: reason.trim() } : {}),
  });
  if (error) {
    revalidatePath(`/merchants/${merchantId}`);
    return { ok: false, message: [...notes, `Not approved: ${error.message}`].join(' ') };
  }

  // Live and hidden from Discovery means nobody can find or book it.
  const listed = await supabase.rpc('rpc_merchant_set_controls', {
    p_merchant_id: merchantId,
    p_explore_visible: true,
  });
  try {
    const email = liveEmailSummary((await liveEmailStatus(supabase, merchantId)).status);
    if (email) notes.push(email);
  } catch {
    // The email state is only reported.
  }

  revalidatePath(`/merchants/${merchantId}`);
  revalidatePath('/merchants');
  const signed = notes.join(' ');
  return listed.error
    ? {
        ok: true,
        message:
          `Approved and live, but not shown in Discovery yet: ${listed.error.message} Switch it on under Status & controls. ${signed}`.trim(),
      }
    : {
        ok: true,
        message:
          `Approved and live, shown in Discovery. Customers can now find and book it. ${signed}`.trim(),
      };
}

/**
 * Homepage placement. Separate from going live on purpose: being open for
 * business and being advertised are two different decisions, and the RPC
 * refuses to feature anything that is not live.
 */
export async function setFeatured(merchantId: string, featured: boolean): Promise<ReviewResult> {
  const supabase = createClient();
  const { error } = await supabase.rpc('rpc_merchant_set_featured', {
    p_merchant_id: merchantId,
    p_featured: featured,
  });
  if (error) return { ok: false, message: error.message };

  revalidatePath(`/merchants/${merchantId}`);
  revalidatePath('/merchants');
  return {
    ok: true,
    message: featured
      ? 'Featured. It now shows in the homepage band.'
      : 'Removed from the homepage band.',
  };
}

export interface Controls {
  accepting_orders?: boolean;
  explore_visible?: boolean;
  concierge_pick?: boolean;
}

/**
 * The four switches on the detail panel, in one audited call. Null leaves a
 * switch alone, so sending only what changed is the whole point — the audit
 * entry then records the action a person actually took.
 */
export async function setControls(merchantId: string, patch: Controls): Promise<ReviewResult> {
  const supabase = createClient();
  const { error } = await supabase.rpc('rpc_merchant_set_controls', {
    p_merchant_id: merchantId,
    ...(patch.accepting_orders !== undefined ? { p_accepting_orders: patch.accepting_orders } : {}),
    ...(patch.explore_visible !== undefined ? { p_explore_visible: patch.explore_visible } : {}),
    ...(patch.concierge_pick !== undefined ? { p_concierge_pick: patch.concierge_pick } : {}),
  });
  if (error) return { ok: false, message: error.message };

  revalidatePath('/merchants');
  revalidatePath(`/merchants/${merchantId}`);
  return { ok: true, message: 'Saved.' };
}

export async function setPaused(
  merchantId: string,
  paused: boolean,
  reason: string,
): Promise<ReviewResult> {
  const supabase = createClient();
  const { error } = await supabase.rpc('rpc_merchant_set_paused', {
    p_merchant_id: merchantId,
    p_paused: paused,
    ...(reason.trim() ? { p_reason: reason.trim() } : {}),
  });
  if (error) return { ok: false, message: error.message };

  revalidatePath('/merchants');
  return { ok: true, message: paused ? 'Listing paused.' : 'Listing live again.' };
}

export async function setMerchantDeactivated(
  merchantId: string,
  deactivated: boolean,
  reason: string,
): Promise<ReviewResult> {
  if (!reason.trim()) {
    return { ok: false, message: 'Enter a reason so the change is recorded in the audit trail.' };
  }

  const supabase = createClient();
  const { error } = await supabase.rpc('rpc_merchant_set_deactivated', {
    p_merchant_id: merchantId,
    p_deactivated: deactivated,
    p_reason: reason.trim(),
  });
  if (error) return { ok: false, message: error.message };

  revalidatePath('/merchants');
  revalidatePath(`/merchants/${merchantId}`);
  return {
    ok: true,
    message: deactivated
      ? 'Merchant deactivated. Its history and account remain intact.'
      : 'Merchant reactivated. Review order intake before enabling it.',
  };
}

export async function deleteMerchant(
  merchantId: string,
  confirmationName: string,
  reason: string,
): Promise<ReviewResult> {
  if (!confirmationName.trim() || !reason.trim()) {
    return { ok: false, message: 'Enter the merchant name and a reason to move it to Deleted.' };
  }

  const supabase = createClient();
  const { error } = await supabase.rpc('rpc_merchant_soft_delete', {
    p_merchant_id: merchantId,
    p_confirmation_name: confirmationName,
    p_reason: reason.trim(),
  });
  if (error) return { ok: false, message: error.message };

  revalidatePath('/merchants');
  revalidatePath(`/merchants/${merchantId}`);
  return {
    ok: true,
    message: 'Merchant moved to Deleted for 90 days. Its financial and audit records are retained.',
  };
}

export async function restoreDeletedMerchant(
  merchantId: string,
  reason: string,
): Promise<ReviewResult> {
  if (!reason.trim()) {
    return {
      ok: false,
      message: 'Enter a reason so the restoration is recorded in the audit trail.',
    };
  }

  const supabase = createClient();
  const { error } = await supabase.rpc('rpc_merchant_restore_deleted', {
    p_merchant_id: merchantId,
    p_reason: reason.trim(),
  });
  if (error) return { ok: false, message: error.message };

  revalidatePath('/merchants');
  revalidatePath(`/merchants/${merchantId}`);
  return {
    ok: true,
    message: 'Merchant restored. Order intake and public visibility remain off until staff review.',
  };
}

/**
 * Suspension is proposed, not done. A different staff member has to approve
 * it — the database enforces that, this just starts the request.
 */
export async function requestSuspension(merchantId: string, reason: string): Promise<ReviewResult> {
  if (!reason.trim()) {
    return { ok: false, message: 'Say why. Whoever approves it sees this.' };
  }

  const supabase = createClient();
  const { error } = await supabase.rpc('rpc_merchant_request_suspension', {
    p_merchant_id: merchantId,
    p_reason: reason.trim(),
  });
  if (error) return { ok: false, message: error.message };

  revalidatePath('/merchants');
  revalidatePath('/');
  return { ok: true, message: 'Sent for approval. Someone else has to sign it off.' };
}

export async function decideApproval(
  requestId: string,
  approve: boolean,
  note: string,
): Promise<ReviewResult> {
  const supabase = createClient();
  const { error } = await supabase.rpc('rpc_approval_decide', {
    p_request_id: requestId,
    p_approve: approve,
    ...(note.trim() ? { p_note: note.trim() } : {}),
  });
  if (error) return { ok: false, message: error.message };

  revalidatePath('/merchants');
  revalidatePath('/');
  return { ok: true, message: approve ? 'Approved.' : 'Rejected.' };
}

/** The API bookings card: what rpc_api_booking_access_read answers. */
export interface ApiBookingAccess {
  enabled: boolean;
  monthly_limit_kes: number | null;
  note: string | null;
  changed_at: string | null;
  changed_by: string | null;
  month_used_kes: number;
  month_bookings: number;
}

/**
 * Switches live API bookings on or off for a merchant, with its monthly
 * limit. Finance's call: the function checks the role and writes the audit
 * entry in the same transaction.
 */
export async function setApiBookingAccess(
  merchantId: string,
  enabled: boolean,
  monthlyLimitKes: number,
  note: string,
): Promise<ReviewResult> {
  const supabase = createClient();
  const { error } = await supabase.rpc('rpc_api_booking_access_set', {
    p_merchant_id: merchantId,
    p_enabled: enabled,
    p_monthly_limit_kes: monthlyLimitKes,
    ...(note.trim() ? { p_note: note.trim() } : {}),
  });
  if (error) return { ok: false, message: error.message };

  revalidatePath(`/merchants/${merchantId}`);
  return {
    ok: true,
    message: enabled ? 'Live API bookings are on.' : 'Live API bookings are off.',
  };
}
