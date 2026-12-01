import type { Metadata } from 'next';

import { CategoryGrid, type GridCategory } from '@/components/categories/category-grid';
import { getHomeCategories } from '@/components/home/home-page';
import { SiteFooter } from '@/components/site-footer';
import { SiteHeader } from '@/components/site-header';
import { CATEGORY_IMAGE_MAP } from '@/lib/categories';
import { getTranslations } from '@/lib/i18n';
import { catalogueTerm } from '@/lib/i18n/catalogue';

export const metadata: Metadata = {
  title: 'All Categories · NexG',
  description: 'Browse all categories and services across Nairobi on NexG.',
};

/**
 * Discovery's 3D category icons (discovery/assets/icons-web, the master list's
 * icon for each category), copied to public/images/category-icons. Adult
 * Section uses the owner's 18+ sign instead (1 Dec 2026).
 */
const ICON_CATEGORIES = new Set([
  'restaurants_food',
  'alcohol_beverages',
  'pharmacy',
  'laundry_cleaning',
  'airport_transfers',
  'travel_tours',
  'experiences',
  'games_sports',
  'beauty',
  'wellness',
  'concierge_services',
  'movers_relocation',
  'premium_services',
  'vehicle_rentals',
  'fashion_apparel',
  'groceries_essentials',
  'marketplace',
  'pets',
  'tech_electronics',
  'flowers_gifts',
  'logistics_shipping',
]);

/**
 * All categories (owner, 1 Dec 2026): one grid of every active category in
 * Discovery's tile style, seven to a row on a wide screen.
 *
 * The read is the homepage's own (components/home/home-page), cached for five
 * minutes with unstable_cache, so this page cannot freeze in the Next 14 Data
 * Cache the way it did in November (lib/supabase/public.ts).
 */
export default async function CategoriesPage() {
  const { locale, t } = await getTranslations();
  const categories = await getHomeCategories();

  const items = categories.flatMap((category): GridCategory[] => {
    const id = category.category;
    const label = catalogueTerm(locale, category.label);
    if (ICON_CATEGORIES.has(id)) {
      return [{ category: id, label, image: `/images/category-icons/${id}.webp` }];
    }
    /* No icon (the 18+ sign, or a category added later): its photo, round. */
    const photo = category.image_url || CATEGORY_IMAGE_MAP[id];
    return photo ? [{ category: id, label, image: photo, round: true }] : [];
  });

  return (
    <>
      <SiteHeader />
      <main className="mx-auto max-w-[90rem] px-4 pb-16 pt-10 sm:px-[30px] sm:pb-20 sm:pt-12 lg:pt-14">
        <h1 className="text-3xl font-extrabold tracking-tight sm:text-4xl lg:text-[2.375rem]">
          {t('home.popular.all')}
        </h1>
        <p className="text-muted mt-2 max-w-3xl text-sm font-semibold">
          {t('cats.lede').replace('{count}', String(items.length))}
        </p>
        <CategoryGrid items={items} />
      </main>
      <SiteFooter />
    </>
  );
}
