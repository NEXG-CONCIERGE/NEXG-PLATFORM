'use client';

import { ChevronRight, Loader2, LocateFixed, Lock, MapPin } from 'lucide-react';
import * as React from 'react';

import { ConfirmPin } from './confirm-pin';
import { accuracyBand, readBestPosition, type ConsentState } from './geolocation';
import { useLocation } from './store';
import type { Place } from './types';

/**
 * The one button that may open the browser's permission prompt.
 *
 * Everything about it is shaped by one fact: a Block is close to
 * permanent. Browsers do not re-ask, and most people never find
 * the padlock menu. So the visitor reads what will happen and
 * what we keep *before* the browser's dialog appears over the
 * top of it, and the request happens inside this click handler
 * and nowhere else.
 *
 * The sub-label changes with the permission state — "Asks first"
 * against "Allowed earlier" — which is read with
 * `permissions.query`, a call that neither prompts nor reads a
 * position. Knowing what the browser will do is not the same as
 * doing it.
 */
export function UseMyLocation({
  onDone,
  onConfirming,
  variant = 'panel',
}: {
  onDone?: () => void;
  /** Told when the confirm view takes this button's place, and when it goes. */
  onConfirming?: (confirming: boolean) => void;
  /** `sheet` is a row in the address picker, drawn on the page ground. */
  variant?: 'panel' | 'sheet';
}) {
  const { consent, setConsent, actions, setPlace, markBlockedNoticeSeen } = useLocation();
  const [busy, setBusy] = React.useState(false);
  const [error, setError] = React.useState<string | null>(null);
  const [pending, setPending] = React.useState<Place | null>(null);

  function confirming(next: Place | null) {
    setPending(next);
    onConfirming?.(next !== null);
  }

  async function ask() {
    setBusy(true);
    setError(null);
    void actions.note('clicked_use_location');

    /* Inside the click: this is the read that may prompt. On a phone
       it refines until the GPS has a building, not a block. */
    const result = await readBestPosition();

    if (!result.ok) {
      setBusy(false);
      setError(result.message);
      if (result.reason === 'denied') {
        setConsent('denied');
        markBlockedNoticeSeen();
        void actions.note('blocked');
      }
      return;
    }

    void actions.note('allowed', { band: accuracyBand(result.fix.accuracy_m) });
    setConsent('granted');

    const [cover, street] = await Promise.all([
      actions.coverage(result.fix.lat, result.fix.lng),
      actions.reverse
        ? actions.reverse(result.fix.lat, result.fix.lng).catch(() => null)
        : Promise.resolve(null),
    ]);
    setBusy(false);

    /*
     * Straight to confirmation, never straight to "done".
     *
     * A browser fix is a circle, not a doorway — hundreds of
     * metres across on a laptop. Accepting it silently is how a
     * rider ends up outside the wrong gate with hot food, so the
     * guest sees the circle and moves the pin.
     */
    confirming({
      label: street?.address_line ?? 'Pinned location',
      address_line: street?.address_line ?? null,
      plus_code: street?.plus_code ?? null,
      /* The lookup is the authority on coverage, the zone and
         the window, so it is spread before the fields only this
         side knows. It always answers with a coverage value, so
         there is no default to set here first. */
      ...cover,
      lat: result.fix.lat,
      lng: result.fix.lng,
      accuracy_m: result.fix.accuracy_m,
      source: 'gps',
    } as Place);
  }

  if (pending) {
    return (
      <ConfirmPin
        candidate={pending}
        onCancel={() => confirming(null)}
        onConfirm={async (confirmed) => {
          await setPlace(confirmed, 'gps');
          confirming(null);
          onDone?.();
        }}
      />
    );
  }

  const unavailable = busy || consent === 'unavailable';

  if (variant === 'sheet') {
    return (
      <div>
        {/* A row like the saved addresses above it: same icon column, same
            two lines. The wider box behind it is the hover and press ground. */}
        <button
          type="button"
          onClick={() => void ask()}
          disabled={unavailable}
          className="active:bg-page/10 [@media(hover:hover)]:hover:bg-page/5 -mx-3 flex min-h-[3.75rem] w-[calc(100%+1.5rem)] items-center gap-3.5 rounded-xl px-3 py-2.5 text-start transition-colors duration-150 disabled:opacity-60"
        >
          <LocateFixed className="h-6 w-6 shrink-0" strokeWidth={1.5} aria-hidden="true" />
          <span className="min-w-0 flex-1">
            <span className="block text-[0.9375rem] font-bold leading-5">
              {busy ? 'Waiting for your browser…' : 'Use my current location'}
            </span>
            <span className="text-muted-light mt-0.5 block text-xs font-medium leading-4">
              {shortSubLabel(consent)}
            </span>
          </span>
          {busy ? (
            <Loader2
              className="text-muted-light h-[1.125rem] w-[1.125rem] shrink-0 animate-spin"
              aria-hidden="true"
            />
          ) : (
            <ChevronRight
              className="text-muted-light h-[1.125rem] w-[1.125rem] shrink-0 rtl:-scale-x-100"
              strokeWidth={1.75}
              aria-hidden="true"
            />
          )}
        </button>

        {error ? (
          <p
            role="alert"
            className="border-page-line text-page-muted mt-2 rounded-xl border px-3.5 py-2.5 text-xs font-medium leading-[1.125rem]"
          >
            {error}
          </p>
        ) : null}
      </div>
    );
  }

  return (
    <div>
      <button
        type="button"
        onClick={() => void ask()}
        disabled={unavailable}
        className="bg-ink flex w-full items-center gap-3 rounded-xl p-3 text-left text-white transition-opacity hover:opacity-90 disabled:opacity-60 sm:p-4"
      >
        <span className="bg-gold flex h-9 w-9 shrink-0 items-center justify-center rounded-full">
          <MapPin className="text-ink h-4 w-4" aria-hidden="true" />
        </span>
        <span className="min-w-0 flex-1">
          <span className="block text-sm font-extrabold">
            {busy ? 'Waiting for your browser…' : 'Use my current location'}
          </span>
          <span className="block text-[0.6875rem] font-semibold text-white/70">
            {subLabel(consent)}
          </span>
        </span>
        <span className="hidden shrink-0 items-center gap-1 text-[0.6875rem] font-extrabold text-white/70 sm:flex">
          <Lock className="h-3 w-3" aria-hidden="true" />
          {consent === 'granted' ? 'Allowed earlier' : 'Asks first'}
        </span>
      </button>

      {error ? (
        <p
          role="alert"
          className="border-border bg-bg text-muted mt-2 rounded-lg border px-3 py-2 text-[0.75rem] font-semibold"
        >
          {error}
        </p>
      ) : null}
    </div>
  );
}

function shortSubLabel(consent: ConsentState): string {
  switch (consent) {
    case 'granted':
      return 'Allowed earlier · tap to refresh';
    case 'denied':
      return 'Blocked · re-enable from the padlock';
    case 'unavailable':
      return 'Not available here · search instead';
    default:
      return 'Your browser asks first';
  }
}

function subLabel(consent: ConsentState): string {
  switch (consent) {
    case 'granted':
      /* Permission already given. On a phone the pin is placed on
         open; this refreshes it. Saying which is the point. */
      return 'You allowed this before — on a phone we place your pin when you open the site. Tap to refresh it.';
    case 'denied':
      return 'Blocked in your browser · re-enable from the padlock in the address bar';
    case 'unavailable':
      return 'This browser cannot share a location — type your address instead';
    default:
      return 'Your browser will ask you to allow it — nothing is read until you say yes. We keep only the delivery pin you confirm.';
  }
}
