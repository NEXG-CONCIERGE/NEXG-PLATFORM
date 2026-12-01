import { findCategory, type DiscoveryCategory } from './taxonomy';

/**
 * The banner cards in the carousel at the top of the Discovery page. Staff manage them in the console (Marketing →
 * Discovery banners, table discovery_banner); the hard-coded list in homepageFeatures.ts is the fallback.
 * Kept free of image imports so the tests can load it.
 */
export interface HomepageFeatureSeed {
  id: string;
  /** Discovery category ids. The first is the one the card opens and labels. */
  categoryIds: string[];
  title: string;
  description: string;
  action: string;
  accent: string;
  image: string;
}

export interface HomepageFeature extends Omit<HomepageFeatureSeed, 'categoryIds'> {
  category: DiscoveryCategory;
  relatedCategories: DiscoveryCategory[];
}

/** A row of discovery_banner as the public read returns it (only switched-on banners inside their dates). */
export interface BannerRow {
  id: string;
  title: string;
  description: string;
  action_label: string;
  accent: string;
  category_ids: string[];
  image_path: string | null;
  builtin_image: string | null;
}

export const BANNER_COLUMNS = 'id,title,description,action_label,accent,category_ids,image_path,builtin_image';
export const BANNER_BUCKET = 'discovery-banners';
/** The carousel shows three cards at a time and loops through clones of its ends, so it needs at least three. */
export const MIN_CAROUSEL_CARDS = 3;

const HEX = /^#[0-9a-f]{6}$/i;
const PATH = /^[0-9a-f-]{36}\.(jpg|png|webp)$/;

/** Cards whose first category Discovery doesn't know are left out; unknown related categories are dropped. */
export function toHomepageFeatures(seeds: readonly HomepageFeatureSeed[]): HomepageFeature[] {
  return seeds.flatMap(({ categoryIds, ...feature }) => {
    const [primaryId, ...relatedIds] = categoryIds;
    const category = findCategory(primaryId);
    if (!category) return [];
    const relatedCategories = relatedIds.flatMap((id) => findCategory(id) ?? []);
    return [{ ...feature, category, relatedCategories }];
  });
}

/**
 * discovery_banner rows → cards. A row needs its words, a colour and a picture Discovery can show: an upload in
 * the public bucket, or one of the pictures shipped with Discovery (`builtinImages`, by file name).
 */
export function bannerRowsToFeatures(rows: unknown, storageOrigin: string, builtinImages: Readonly<Record<string, string>>): HomepageFeature[] {
  if (!Array.isArray(rows)) return [];
  const seeds = rows.flatMap((value): HomepageFeatureSeed[] => {
    const row = value as Partial<BannerRow> | null;
    if (!row || typeof row !== 'object') return [];
    const text = (field: unknown) => (typeof field === 'string' ? field.trim() : '');
    const title = text(row.title);
    const description = text(row.description);
    const action = text(row.action_label);
    const accent = text(row.accent);
    const categoryIds = Array.isArray(row.category_ids) ? row.category_ids.filter((id): id is string => typeof id === 'string') : [];
    const image = typeof row.image_path === 'string' && PATH.test(row.image_path)
      ? `${storageOrigin}/storage/v1/object/public/${BANNER_BUCKET}/${row.image_path}`
      : typeof row.builtin_image === 'string' ? builtinImages[row.builtin_image] : undefined;
    if (typeof row.id !== 'string' || !title || !description || !action || !HEX.test(accent) || !categoryIds.length || !image) return [];
    return [{ id: row.id, categoryIds, title, description, action, accent, image }];
  });
  return toHomepageFeatures(seeds);
}

/** With fewer than three cards the carousel repeats them, each copy with its own id. */
export function fillCarousel(features: readonly HomepageFeature[]): HomepageFeature[] {
  if (!features.length || features.length >= MIN_CAROUSEL_CARDS) return [...features];
  const filled: HomepageFeature[] = [];
  for (let index = 0; filled.length < MIN_CAROUSEL_CARDS; index += 1) {
    const feature = features[index % features.length]!;
    const round = Math.floor(index / features.length);
    filled.push(round ? { ...feature, id: `${feature.id}~${round}` } : feature);
  }
  return filled;
}
