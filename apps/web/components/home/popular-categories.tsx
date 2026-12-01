'use client';

import { ArrowRight } from 'lucide-react';
import Image from 'next/image';
import Link from 'next/link';
import { recordCategorySignal } from '@/lib/category-signal';
import { discoverCategoryHref } from '@/lib/discover-links';

/**
 * Popular categories: photo tiles that open Explore for one category,
 * narrowed to the merchants that deliver to where the visitor is.
 *
 * "Near you" is the visitor's pinned spot when there is one (passed as
 * `near=lat,lng`, which Explore turns into a delivery-distance filter);
 * otherwise their city, so a tile never opens the wrong city's listing.
 * A guess from the connection is not a spot, so it only sets the city.
 */

export interface PopularCategory {
  key: string;
  label: string;
  /** The stock photo's path; imageUrl is one uploaded in the admin. */
  image: string;
  imageUrl?: string | null;
  /** A merchant category for Discovery, or a fixed destination. */
  category?: string;
  href?: string;
}

export function PopularCategories({
  heading,
  sub,
  allLabel,
  allHref = '/categories',
  items,
  layout = 'row',
}: {
  heading: string;
  sub: string;
  /** The "All categories" link; left out to hide it. */
  allLabel?: string;
  /** Where "All categories" goes: the page, or the full list further down it. */
  allHref?: string;
  items: PopularCategory[];
  /** One scrolling row (homepage) or a wrapping grid (/categories). */
  layout?: 'row' | 'grid';
}) {
  const hrefFor = (item: PopularCategory) => {
    if (item.href) return item.href;
    return discoverCategoryHref(item.category);
  };

  return (
    <>
      <div data-reveal-head className="flex flex-wrap items-end justify-between gap-3">
        <div>
          <h2 className="text-3xl font-extrabold tracking-tight sm:text-4xl lg:text-[2.375rem]">
            {heading}
          </h2>
          <p className="text-muted mt-2 text-sm font-semibold">{sub}</p>
        </div>
        {allLabel && (
          <Link
            href={allHref}
            className="hover:text-gold-text inline-flex items-center gap-1.5 text-sm font-bold underline underline-offset-4 transition-colors"
          >
            {allLabel}
            <ArrowRight className="h-4 w-4" aria-hidden="true" />
          </Link>
        )}
      </div>

      {/* Row: scrolls sideways on a phone, nine across on desktop. Grid: wraps. */}
      <ul
        className={
          layout === 'row'
            ? '-mx-4 mt-8 flex gap-3 overflow-x-auto px-4 pb-2 [scrollbar-width:none] sm:-mx-[30px] sm:gap-4 sm:px-[30px] lg:mx-0 lg:grid lg:grid-cols-9 lg:overflow-visible lg:px-0 [&::-webkit-scrollbar]:hidden'
            : 'mt-8 grid grid-cols-3 gap-x-3 gap-y-6 sm:grid-cols-5 sm:gap-x-4 lg:grid-cols-9'
        }
      >
        {items.map((item) => (
          <li
            data-reveal-item
            key={item.key}
            className={layout === 'row' ? 'w-[6.75rem] shrink-0 sm:w-32 lg:w-auto' : undefined}
          >
            <Link
              href={hrefFor(item)}
              onClick={() => recordCategorySignal(item.category, 'visit')}
              className="focus-visible:ring-gold group block rounded-2xl focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-offset-2"
            >
              <span className="shadow-card bg-surface relative block aspect-square overflow-hidden rounded-full">
                <Image
                  src={item.imageUrl || item.image}
                  alt=""
                  fill
                  sizes="(min-width: 1024px) 10vw, 8rem"
                  className="object-cover transition-transform duration-300 group-hover:scale-105"
                  /* Vercel's image resizer is out of quota (402): serve the file. */
                  unoptimized
                />
              </span>
              <span className="mt-2.5 block text-center text-[0.8125rem] font-bold leading-tight">
                {item.label}
              </span>
            </Link>
          </li>
        ))}
      </ul>
    </>
  );
}
