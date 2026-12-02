import { publicSiteOrigin } from './catalogues';

/**
 * Discovery's banner cards (Marketing → Discovery banners; table discovery_banner, 20270374000100).
 * The carousel at the top of the Discovery page reads them; discovery/src/data/homepageBanners.ts is its side.
 */
export const BANNER_BUCKET = 'discovery-banners';
export const BANNER_MAX_BYTES = 5 * 1024 * 1024;
export const BANNER_TYPES: Record<string, string> = {
  'image/jpeg': 'jpg',
  'image/png': 'png',
  'image/webp': 'webp',
};
export const LIMITS = { title: 60, description: 160, action: 40, categories: 4 } as const;

/**
 * Discovery's categories, in its menu order, by Discovery id (not the console's category keys: Courier Services
 * is `courier-services` there). lib/discovery-banners.test.ts checks this list against Discovery's navigation.
 */
export const DISCOVERY_CATEGORIES: readonly { id: string; label: string }[] = [
  { id: 'restaurants-food', label: 'Food & Restaurant' },
  { id: 'alcohol-beverages', label: 'Alcohol & Beverages' },
  { id: 'pharmacy', label: 'Pharmaceutical Services' },
  { id: 'laundry-cleaning', label: 'Laundry Services' },
  { id: 'airport-transfers', label: 'Airport Transfers' },
  { id: 'travel-tours', label: 'Travels & Tours' },
  { id: 'experiences', label: 'Events & Experiences' },
  { id: 'adults-only', label: 'Adult Section' },
  { id: 'games-sports', label: 'Games & Sports' },
  { id: 'beauty', label: 'Beauty & Cosmetics' },
  { id: 'wellness', label: 'Wellness, Spa, Fitness & Nutrition' },
  { id: 'concierge-services', label: 'Concierge Services' },
  { id: 'movers-relocation', label: 'Movers & Relocation' },
  { id: 'premium-services', label: 'Premium Services & Reservations' },
  { id: 'vehicle-rentals', label: 'Car Hire & Vehicle Services' },
  { id: 'fashion-apparel', label: 'Apparels & Clothing' },
  { id: 'groceries-essentials', label: 'Green & Groceries' },
  { id: 'marketplace', label: 'Marketplace' },
  { id: 'pets', label: 'Pets' },
  { id: 'tech-electronics', label: 'Electronics & Technology' },
  { id: 'flowers-gifts', label: 'Flowers & Gifts' },
  { id: 'courier-services', label: 'Courier Services' },
];

export function categoryLabel(id: string): string {
  return DISCOVERY_CATEGORIES.find((category) => category.id === id)?.label ?? id;
}

/** Discovery's card tag: "Food & Restaurant"; its own labels write "and" as "&". */
export function tagLabel(id: string): string {
  return categoryLabel(id).replace(/\s+and\s+/gi, ' & ');
}

export interface BannerRow {
  id: string;
  slug: string | null;
  title: string;
  description: string;
  action_label: string;
  accent: string;
  category_ids: string[];
  image_path: string | null;
  builtin_image: string | null;
  sort: number;
  is_active: boolean;
  starts_at: string | null;
  ends_at: string | null;
  updated_at: string;
}

/** Where a banner's picture is: an upload in Storage, or one shipped with Discovery on the website. */
export function bannerImageUrl(
  banner: Pick<BannerRow, 'image_path' | 'builtin_image'>,
  supabaseUrl: string,
): string | null {
  if (banner.image_path) {
    return `${supabaseUrl.replace(/\/$/, '')}/storage/v1/object/public/${BANNER_BUCKET}/${banner.image_path}`;
  }
  if (banner.builtin_image) {
    return `${publicSiteOrigin().replace(/\/$/, '')}/discover/assets/homepage-features/${banner.builtin_image}`;
  }
  return null;
}

export type BannerState = 'live' | 'scheduled' | 'ended' | 'off';

/** What a visitor sees now: on and inside its dates is live. */
export function bannerState(
  banner: Pick<BannerRow, 'is_active' | 'starts_at' | 'ends_at'>,
  now = new Date(),
): BannerState {
  if (!banner.is_active) return 'off';
  if (banner.starts_at && new Date(banner.starts_at) > now) return 'scheduled';
  if (banner.ends_at && new Date(banner.ends_at) <= now) return 'ended';
  return 'live';
}

/** A stored time → the value of a datetime-local input, in Nairobi (UTC+3, no daylight saving). */
export function toNairobiInput(iso: string | null): string {
  if (!iso) return '';
  const shifted = new Date(new Date(iso).getTime() + 3 * 60 * 60 * 1000);
  return shifted.toISOString().slice(0, 16);
}

/** A datetime-local value typed in Nairobi time → an ISO time. Blank stays blank. */
export function fromNairobiInput(value: string): string | null {
  if (!value) return null;
  const parsed = new Date(`${value}:00+03:00`);
  return Number.isNaN(parsed.getTime()) ? null : parsed.toISOString();
}

export function formatNairobi(iso: string): string {
  return new Intl.DateTimeFormat('en-GB', {
    timeZone: 'Africa/Nairobi',
    day: 'numeric',
    month: 'short',
    year: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
  }).format(new Date(iso));
}
