'use client';

import Link from 'next/link';
import * as React from 'react';

import { PRELOAD_DWELL_MS, mayPreload } from '@/lib/console-preload';

type LinkProps = React.ComponentProps<typeof Link>;

/**
 * A sidebar link that loads its page ahead of the click.
 *
 * Until the pointer settles on it, it preloads nothing: the automatic preload
 * of every visible link fetched no page content for these server-rendered
 * pages and cost a request each. Once the pointer has rested on the link for
 * a moment, keyboard focus has stayed on it, or it is being pressed, the page
 * itself is fetched, so the click that follows shows it without waiting for
 * the server. Sweeping the pointer down the sidebar fetches nothing.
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
  /* The page already on screen has nothing to load ahead. */
  const allowed = mayPreload(href) && rest['aria-current'] !== 'page';
  const [warm, setWarm] = React.useState(false);
  const dwell = React.useRef<number | null>(null);

  const cancel = React.useCallback(() => {
    if (dwell.current !== null) {
      window.clearTimeout(dwell.current);
      dwell.current = null;
    }
  }, []);
  const settle = React.useCallback(() => {
    if (!allowed) return;
    cancel();
    dwell.current = window.setTimeout(() => {
      dwell.current = null;
      setWarm(true);
    }, PRELOAD_DWELL_MS);
  }, [allowed, cancel]);
  const leave = React.useCallback(() => {
    cancel();
    setWarm(false);
  }, [cancel]);

  React.useEffect(() => cancel, [cancel]);

  return (
    <Link
      {...rest}
      href={href}
      prefetch={allowed && warm}
      onMouseEnter={(event) => {
        onMouseEnter?.(event);
        settle();
      }}
      onMouseLeave={(event) => {
        onMouseLeave?.(event);
        leave();
      }}
      onFocus={(event) => {
        onFocus?.(event);
        settle();
      }}
      onBlur={(event) => {
        onBlur?.(event);
        leave();
      }}
      onPointerDown={(event) => {
        onPointerDown?.(event);
        /* A press is as sure as it gets: no need to wait. */
        if (allowed && event.button === 0) {
          cancel();
          setWarm(true);
        }
      }}
    />
  );
}
