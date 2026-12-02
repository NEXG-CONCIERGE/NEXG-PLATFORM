'use client';

import { ShoppingBag } from 'lucide-react';
import Link from 'next/link';
import * as React from 'react';

import { storedCartCount, useOptionalCart } from './cart-provider';

/**
 * The cart in the site header, where the notifications bell was
 * (owner, 23 Nov 2026: "replace notifications icon with cart icon").
 * Notifications moved to the account page, under the account menu.
 *
 * Shown only while the basket holds something (owner, 1 Dec 2026: "Hide an
 * empty cart on navbar, only show it when a user had added something to
 * cart"). It appears with the first item, signed in or not, and goes again
 * when the basket is emptied or the order is placed. Until the stored basket
 * has been read it stays hidden, so an empty cart never flashes on load.
 * Outside <CartProvider> (Discovery) the count comes from this browser's
 * stored basket.
 */
export function HeaderCart() {
  const cart = useOptionalCart();
  const stored = useStoredCount(cart === null);
  const count = cart ? (cart.ready ? cart.count : 0) : stored;
  if (count <= 0) return null;
  const label = `Cart, ${count} ${count === 1 ? 'item' : 'items'}`;

  return (
    <Link
      href="/checkout"
      aria-label={label}
      className="focus-visible:ring-gold text-gold relative flex h-10 w-10 shrink-0 items-center justify-center rounded-full border border-white/15 bg-white/[0.04] transition-colors hover:bg-white/[0.08] focus-visible:outline-none focus-visible:ring-2 sm:h-11 sm:w-11"
    >
      <ShoppingBag className="h-4 w-4" aria-hidden="true" />
      <span
        className="bg-danger absolute -right-1 -top-1 flex h-[1.1rem] min-w-[1.1rem] items-center justify-center rounded-full px-1 text-[0.625rem] font-extrabold text-white ring-2 ring-[#0b0907]"
        aria-hidden="true"
      >
        {count > 99 ? '99+' : count}
      </span>
    </Link>
  );
}

/** The stored basket's item count, kept current across tabs; 0 until read or when off. */
function useStoredCount(enabled: boolean): number {
  const [count, setCount] = React.useState(0);
  React.useEffect(() => {
    if (!enabled) return;
    const update = () => setCount(storedCartCount());
    update();
    window.addEventListener('storage', update);
    return () => window.removeEventListener('storage', update);
  }, [enabled]);
  return count;
}
