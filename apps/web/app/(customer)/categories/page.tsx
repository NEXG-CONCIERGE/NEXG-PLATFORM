import type { Metadata } from 'next';

import { getCategorySignals, getHomeCategories } from '@/components/home/home-page';
import { PopularCategories } from '@/components/home/popular-categories';
import { Reveal } from '@/components/reveal';
import { SiteFooter } from '@/components/site-footer';
import { SiteHeader } from '@/components/site-header';
import { CATEGORY_IMAGE_MAP, popularTiles } from '@/lib/categories';
import { getTranslations } from '@/lib/i18n';
import { catalogueTerm } from '@/lib/i18n/catalogue';

export const metadata: Metadata = {
  title: 'All Categories · NexG',
  description: 'Browse all categories and services across Nairobi on NexG.',
};

/**
 * All categories, in the owner's reference look (1 Dec 2026): the homepage's
 * Popular categories row of round photo tiles, then every active category as
 * the same tiles in a wrapping grid. "All categories" jumps to that grid.
 *
 * The reads are the homepage's own (components/home/home-page), cached for
 * five minutes with unstable_cache, so this page cannot freeze in the Next 14
 * Data Cache the way it did in November (lib/supabase/public.ts).
 */
export default async function CategoriesPage() {
  const { locale, t } = await getTranslations();
  const [categories, signals] = await Promise.all([getHomeCategories(), getCategorySignals()]);

  const popular = popularTiles(t, categories, signals);
  /* Every active category with a photo: an uploaded one, else the stock one. */
  const all = categories.flatMap((category) => {
    const image = CATEGORY_IMAGE_MAP[category.category] ?? '';
    if (!image && !category.image_url) return [];
    return [
      {
        key: category.category,
        category: category.category,
        label: catalogueTerm(locale, category.label),
        image,
        imageUrl: category.image_url,
      },
    ];
  });

  return (
    <>
      <SiteHeader />
      <main>
        <h1 className="sr-only">{t('cats.eyebrow')}</h1>
        <section className="mx-auto max-w-[120rem] px-4 pb-6 pt-10 sm:px-[30px] sm:pt-12 lg:pt-14">
          <Reveal variant="iris">
            <PopularCategories
              heading={t('home.popular.heading')}
              sub={t('home.popular.sub')}
              allLabel={t('home.popular.all')}
              allHref="#all"
              items={popular}
            />
          </Reveal>
        </section>

        <section
          id="all"
          className="mx-auto max-w-[120rem] scroll-mt-20 px-4 pb-16 pt-6 sm:px-[30px] sm:pb-20"
        >
          <PopularCategories
            heading={t('home.popular.all')}
            sub={t('cats.lede').replace('{count}', String(all.length))}
            items={all}
            layout="grid"
          />
        </section>
      </main>
      <SiteFooter />
    </>
  );
}
