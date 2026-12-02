'use client';

import Link from 'next/link';
import { recordCategorySignal } from '@/lib/category-signal';
import { discoverCategoryHref } from '@/lib/discover-links';

export interface GridCategory {
  category: string;
  label: string;
  /** Discovery's 3D icon for the category, or a photo when it has none. */
  image: string;
  /** Draw the picture as a disc (the round 18+ sign) rather than an icon. */
  round?: boolean;
}

/**
 * Every category as Discovery's category tiles (discovery/src/styles.css,
 * .category-tile): the 3D icon on a dark rounded square, its name under it.
 * A little larger than Discovery's 100 px, seven to a row on a wide screen.
 */
export function CategoryGrid({ items }: { items: GridCategory[] }) {
  return (
    <ul className="mt-8 grid grid-cols-3 gap-x-3 gap-y-7 sm:grid-cols-4 sm:gap-x-5 md:grid-cols-5 lg:grid-cols-7 lg:gap-x-6 lg:gap-y-9">
      {items.map((item, index) => (
        <li key={item.category}>
          <Link
            href={discoverCategoryHref(item.category)}
            onClick={() => recordCategorySignal(item.category, 'visit')}
            className="focus-visible:ring-gold group flex flex-col items-center gap-3 rounded-[1.75rem] text-center focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-offset-4"
          >
            <span className="grid aspect-square w-full max-w-[9.5rem] place-items-center overflow-hidden rounded-[1.5rem] bg-gradient-to-br from-[#273236] to-[#182226] shadow-[0_6px_18px_rgba(17,19,21,0.18)] transition duration-200 group-hover:-translate-y-0.5 group-hover:from-[#303b3d] group-hover:to-[#1b2529] group-active:scale-[0.97] sm:rounded-[1.75rem]">
              {/* Plain <img>: the icons are small WebP copies, and Vercel's resizer is out of quota. */}
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img
                src={item.image}
                alt=""
                width={152}
                height={152}
                loading={index < 14 ? 'eager' : 'lazy'}
                decoding="async"
                className={
                  item.round
                    ? 'h-[72%] w-[72%] rounded-full object-cover'
                    : 'h-[84%] w-[84%] object-contain'
                }
              />
            </span>
            <span className="text-ink max-w-[9.5rem] text-[0.8125rem] font-bold leading-snug [text-wrap:balance] sm:text-sm dark:text-white">
              {item.label}
            </span>
          </Link>
        </li>
      ))}
    </ul>
  );
}
