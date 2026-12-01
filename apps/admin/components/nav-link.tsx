'use client';

import Link from 'next/link';
import { useRouter } from 'next/navigation';
import * as React from 'react';

import { PRELOAD_DWELL_MS, mayPreload } from '@/lib/console-preload';

type LinkProps = React.ComponentProps<typeof Link>;

/**
 * A sidebar link that loads its page ahead of the click.
 *
 * It never preloads automatically: the automatic preload of every visible
 * link fetched no page content for these server-rendered pages and cost a
 * request each. Once the pointer has rested on the link for a moment,
 * keyboard focus has stayed on it, or it is being pressed, the page itself is
 * fetched, so the click that follows shows it without waiting for the server.
 * Sweeping the pointer down the sidebar fetches nothing.
 *
 * The fetch goes through the router rather than the link's `prefetch` prop.
 * The prop preloads a given address once per page load and never again; the
 * router keeps its own record of what it holds and for how long, so resting
 * on the same link a minute later fetches a fresh copy.
 *
 * What may be preloaded is decided in lib/console-preload.ts.
 */
export function NavLink({
  href,
  onMouseEnter,
  onMouseLeave,
  onFocus,
  onBlur,
  onPointerDown,
  ...rest
}: Omit<LinkProps, 'href' | 'prefetch'> & { href: string }) {
  const router = useRouter();
  /* The page already on screen has nothing to load ahead. */
  const allowed = mayPreload(href) && rest['aria-current'] !== 'page';
  const dwell = React.useRef<number | null>(null);

  const cancel = React.useCallback(() => {
    if (dwell.current !== null) {
      window.clearTimeout(dwell.current);
      dwell.current = null;
    }
  }, []);
  const preload = React.useCallback(() => {
    cancel();
    if (allowed) router.prefetch(href);
  }, [allowed, cancel, href, router]);
  const settle = React.useCallback(() => {
    cancel();
    if (allowed) dwell.current = window.setTimeout(preload, PRELOAD_DWELL_MS);
  }, [allowed, cancel, preload]);

  React.useEffect(() => cancel, [cancel]);

  return (
    <Link
      {...rest}
      href={href}
      prefetch={false}
      onMouseEnter={(event) => {
        onMouseEnter?.(event);
        settle();
      }}
      onMouseLeave={(event) => {
        onMouseLeave?.(event);
        cancel();
      }}
      onFocus={(event) => {
        onFocus?.(event);
        settle();
      }}
      onBlur={(event) => {
        onBlur?.(event);
        cancel();
      }}
      onPointerDown={(event) => {
        onPointerDown?.(event);
        /* A press is as sure as it gets: no need to wait. */
        if (event.button === 0) preload();
      }}
    />
  );
}
