'use client';

import { ChevronDown, MapPin } from 'lucide-react';
import * as React from 'react';

import { Panel } from './panel';
import { useLocation } from './store';
import type { ChipState } from './types';

/**
 * The "Deliver to" chip, in the global header on every public
 * page.
 *
 * It is one component reading one store, so Home, Explore, a
 * merchant page, Help, Careers, Legal and the QR landing cannot
 * disagree about where the order is going. The chip is also the
 * only control that changes it — there is no second address
 * picker further down a page to get out of step with this one.
 *
 * The status dot is the honesty mechanism and the reason this is
 * not just a label. Gold means nothing is set, amber means we
 * guessed a city from the connection, green means a confirmed
 * pin. A visitor can tell at a glance whether the prices they
 * are looking at are real, which is the whole point of putting
 * it here rather than at checkout.
 */

const DOT: Record<ChipState, string> = {
  empty: 'bg-gold',
  city: 'bg-gold',
  set: 'bg-success',
  qr: 'bg-success',
  room: 'bg-success',
  outside: 'bg-success',
  unlaunched: 'bg-gold',
};

export function DeliverToChip({ tone = 'light' }: { tone?: 'light' | 'dark' }) {
  const { place, chip, sheetOpen, panelOpen, setPanelOpen, openSheet } = useLocation();
  const ref = React.useRef<HTMLDivElement>(null);

  /* Click-away and Escape, because this opens over a page
     somebody is reading and must never be something they have to
     work out how to close. */
  React.useEffect(() => {
    if (!panelOpen) return;
    function onDown(event: MouseEvent) {
      if (ref.current && !ref.current.contains(event.target as Node)) setPanelOpen(false);
    }
    function onKey(event: KeyboardEvent) {
      if (event.key === 'Escape') setPanelOpen(false);
    }
    document.addEventListener('mousedown', onDown);
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('mousedown', onDown);
      document.removeEventListener('keydown', onKey);
    };
  }, [panelOpen, setPanelOpen]);

  const { title, hint, name } = describe(chip, place);
  /* The header pill has room for a few words, so it shows the place alone
     ("Nairobi") and, with nothing set, the hero pill's own "Set location".
     The whole line stays in its label for a screen reader. */
  const short = chip === 'empty' ? 'Set location' : name;

  /* The wrapper and the button may both shrink (min-w-0), so in a crowded
     header row the title truncates instead of pushing the row wider than
     a small phone. */
  return (
    <div ref={ref} className="relative flex min-w-0">
      <button
        type="button"
        onClick={() => {
          setPanelOpen(false);
          openSheet('header');
        }}
        aria-expanded={sheetOpen || panelOpen}
        aria-haspopup="dialog"
        aria-label={`Deliver to ${title}. Change the delivery location.`}
        className={
          tone === 'dark'
            ? 'focus-visible:ring-gold flex h-10 min-w-0 max-w-[11rem] items-center gap-2 rounded-full border border-white/15 bg-white/[0.04] px-3 text-left text-white transition-colors hover:bg-white/[0.08] focus-visible:outline-none focus-visible:ring-2 sm:h-11 sm:max-w-[13rem] sm:px-4'
            : 'border-border bg-surface hover:border-ink/40 flex max-w-full items-center gap-2 rounded-xl border px-2 py-1.5 text-left transition-colors sm:gap-3 sm:px-3 sm:py-2'
        }
      >
        {tone === 'dark' ? (
          <>
            <MapPin
              className="text-gold h-4 w-4 shrink-0"
              aria-hidden="true"
              fill="currentColor"
              stroke="#0b0907"
            />
            <span className="truncate text-[0.8125rem] font-bold sm:text-sm">{short}</span>
            <ChevronDown className="h-3.5 w-3.5 shrink-0 text-white/70" aria-hidden="true" />
          </>
        ) : (
          <>
            <span className="relative shrink-0">
              <span
                className={`flex h-8 w-8 items-center justify-center rounded-lg ${
                  chip === 'empty' || chip === 'city' ? 'bg-gold' : 'bg-ink'
                }`}
              >
                <MapPin
                  className={`h-4 w-4 ${chip === 'empty' || chip === 'city' ? 'text-ink' : 'text-gold'}`}
                  aria-hidden="true"
                />
              </span>
              <span
                className={`absolute -right-0.5 -top-0.5 h-2.5 w-2.5 rounded-full ring-2 ${DOT[chip]} ring-surface`}
                aria-hidden="true"
              />
            </span>

            <span className="min-w-0">
              <span className="text-gold block text-[0.5625rem] font-extrabold uppercase tracking-[0.12em]">
                Deliver to
              </span>
              <span className="text-ink block truncate text-[0.8125rem] font-extrabold sm:text-sm">
                {title}
              </span>
            </span>

            <span className="border-border hidden shrink-0 border-l pl-3 text-right md:block">
              <span className="text-muted-light block text-[0.6875rem] font-semibold">{hint}</span>
              <span className="text-gold block text-[0.6875rem] font-extrabold">Change</span>
            </span>
          </>
        )}
      </button>

      {panelOpen ? <Panel /> : null}
    </div>
  );
}

/**
 * The words for where the order is going.
 *
 * Every state names its own source. "Nairobi (estimated)" is a
 * different promise from "Home · [Estate], Lavington", and a chip
 * that rendered both as plain place names would let somebody read
 * city-wide estimates as a quoted price.
 *
 * `title` is the whole line. `name` is the place alone and
 * `estimated` says whether it is only a guess, for a control that
 * sets the two apart (the menu and the address picker) or has room
 * for the name only (the header chip).
 */
export function describe(
  chip: ChipState,
  place: {
    label?: string;
    city?: string | null;
    zone?: string | null;
    eta_min?: number | null;
    eta_max?: number | null;
    nearest_km?: number | null;
  } | null,
): { title: string; hint: string; name: string; estimated: boolean } {
  const named = (name: string, hint: string) => ({ title: name, hint, name, estimated: false });
  /* A city worked out from the connection: a guess, and said to be one. */
  const guessed = (name: string, hint: string) => ({
    title: `${name} (estimated)`,
    hint,
    name,
    estimated: true,
  });

  switch (chip) {
    case 'empty':
      return named('Choose a delivery location', 'Prices and merchants depend on it');
    case 'city':
      return guessed(place?.city ?? 'Your city', 'Add your address for exact prices');
    case 'qr':
      return named(place?.label ?? 'Your host’s place', "From your host's QR card");
    case 'room':
      return named(place?.label ?? 'Your room', 'Charge to room available');
    case 'outside':
      return named(place?.label ?? 'That address', 'Outside coverage');
    case 'unlaunched':
      return guessed(place?.city ?? 'That city', 'Not live yet');
    case 'set':
    default: {
      const window =
        place?.eta_min && place?.eta_max ? `${place.eta_min}–${place.eta_max} min` : null;
      return named(
        place?.label ?? 'Your address',
        /* No zone is not a problem — a point inside a city's radius is
           served — so the city stands in where a zone name would go. */
        [place?.zone ?? place?.city, window].filter(Boolean).join(' · ') || 'Confirmed pin',
      );
    }
  }
}
