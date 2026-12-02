'use server';

import { revalidatePath } from 'next/cache';

import { BANNER_BUCKET } from '@/lib/discovery-banners';
import { createClient } from '@/lib/supabase/server';

/**
 * Changing Discovery's banner cards. The rules (who may, field limits, a picture for a new
 * card, the audit log) live in the rpc_discovery_banner_* functions (20270374000100).
 */
export interface BannerOutcome {
  ok: boolean;
  message?: string;
  id?: string;
}

export interface BannerInput {
  title: string;
  description: string;
  action_label: string;
  accent: string;
  category_ids: string[];
  /** A new upload; null keeps the banner's current picture. */
  image_path: string | null;
  is_active: boolean;
  starts_at: string | null;
  ends_at: string | null;
}

function failed(error: { message: string } | null): BannerOutcome | null {
  return error ? { ok: false, message: error.message } : null;
}

export async function saveBanner(id: string | null, banner: BannerInput): Promise<BannerOutcome> {
  const supabase = createClient();
  const previous = id
    ? (await supabase.from('discovery_banner').select('image_path').eq('id', id).maybeSingle()).data
        ?.image_path
    : null;

  const { data, error } = await supabase.rpc('rpc_discovery_banner_save', {
    // A new banner has no id yet; the function takes null for one.
    p_id: id as string,
    p_banner: { ...banner },
  });
  const bad = failed(error);
  if (bad) return bad;

  /* A replaced upload is no longer shown anywhere. */
  if (previous && banner.image_path && previous !== banner.image_path) {
    await supabase.storage.from(BANNER_BUCKET).remove([previous]);
  }
  revalidatePath('/discovery-banners');
  return { ok: true, id: (data as { id?: string } | null)?.id };
}

export async function setBannerActive(id: string, active: boolean): Promise<BannerOutcome> {
  const { error } = await createClient().rpc('rpc_discovery_banner_set_active', {
    p_id: id,
    p_active: active,
  });
  const bad = failed(error);
  if (bad) return bad;
  revalidatePath('/discovery-banners');
  return { ok: true };
}

export async function reorderBanners(ids: string[]): Promise<BannerOutcome> {
  const { error } = await createClient().rpc('rpc_discovery_banner_reorder', { p_ids: ids });
  const bad = failed(error);
  if (bad) return bad;
  revalidatePath('/discovery-banners');
  return { ok: true };
}

export async function deleteBanner(id: string): Promise<BannerOutcome> {
  const supabase = createClient();
  const { data, error } = await supabase.rpc('rpc_discovery_banner_delete', { p_id: id });
  const bad = failed(error);
  if (bad) return bad;
  const path = (data as { image_path?: string | null } | null)?.image_path;
  if (path) await supabase.storage.from(BANNER_BUCKET).remove([path]);
  revalidatePath('/discovery-banners');
  return { ok: true };
}

/** An upload the person abandoned (the form was closed without saving). */
export async function discardUpload(path: string): Promise<void> {
  const supabase = createClient();
  const { data } = await supabase
    .from('discovery_banner')
    .select('id')
    .eq('image_path', path)
    .maybeSingle();
  if (!data) await supabase.storage.from(BANNER_BUCKET).remove([path]);
}
