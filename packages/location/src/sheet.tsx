'use client';

import * as Dialog from '@radix-ui/react-dialog';
import {
  ArrowLeft,
  Briefcase,
  Check,
  Home,
  Loader2,
  MapPin,
  Pencil,
  Plus,
  Trash2,
  X,
} from 'lucide-react';
import * as React from 'react';

import { describe } from './chip';
import { ConfirmPin } from './confirm-pin';
import { Panel } from './panel';
import { useLocation } from './store';
import type { Place, ResolutionStep, SavedPlace } from './types';

/**
 * "Delivery address": the address picker.
 *
 * The same picker as the NexG app, opened from every control that shows
 * where an order is going: the header chip, the menu's location row, the
 * hero pill and checkout. A sheet from the bottom edge on a phone, the
 * same list in a box on a laptop.
 *
 * Three views, one at a time:
 *
 *   - the list: the places saved on this device or in the account, the
 *     one being delivered to marked with a tick, and "Add a new address";
 *   - add: the search, and the one button that may read a position
 *     (docs/location.md), both behind "Add a new address" so the list
 *     itself asks nothing of the browser;
 *   - edit: the details a rider needs for a place already saved, and the
 *     way to remove it.
 *
 * It opens over a rendered page, never over a blank screen and never
 * blocking the paint. A visitor who closes it still has a readable site,
 * which is why the ladder falls back to an estimated city rather than a
 * wall.
 */

type View = { name: 'list' } | { name: 'add' } | { name: 'edit'; place: SavedPlace };

const LIST: View = { name: 'list' };
const ADD: View = { name: 'add' };

const TITLE: Record<View['name'], string> = {
  list: 'Delivery address',
  add: 'Add a new address',
  edit: 'Edit address',
};

/** Where focus goes back to when "Add a new address" is left. */
const ADD_BUTTON = ':add';

/** The curve iOS uses for its own sheets: quick to start, slow to settle. */
const EASE = 'cubic-bezier(0.32, 0.72, 0, 1)';

const useIsomorphicLayoutEffect =
  typeof window === 'undefined' ? React.useEffect : React.useLayoutEffect;

const cx = (...parts: (string | false | null | undefined)[]) => parts.filter(Boolean).join(' ');

/* The quiet round control in the header: Back and Close. It sits on the
   picker's own ground, so its colours are the page's, set by hand. */
const ROUND =
  'tap-area border-page-line text-page flex h-10 w-10 shrink-0 items-center justify-center rounded-full border bg-white transition-[transform,border-color] duration-150 active:scale-[0.96] dark:border-white/15 dark:bg-white/[0.04] [@media(hover:hover)]:hover:border-ink/40 dark:[@media(hover:hover)]:hover:border-white/40';

/* A row's hover and press ground. Hover only where there is a pointer
   that hovers: on a phone it would stick after the tap. */
const ROW_GROUND =
  'transition-colors duration-150 active:bg-page/10 [@media(hover:hover)]:hover:bg-page/5';

export function LocationSheet({
  /** Open by itself on a first visit. Off where the page asks in its own way. */
  autoOpen = true,
}: { autoOpen?: boolean } = {}) {
  const {
    sheetOpen,
    closeSheet,
    openSheet,
    place,
    step,
    chip,
    asked,
    ready,
    savedPlaces,
    setPlace,
    updateSaved,
    forget,
    actions,
  } = useLocation();

  const [view, setView] = React.useState<View>(LIST);
  /* True once one view has been swapped for another. Only a swap fades its
     content in; the first view arrives with the sheet itself. */
  const [swapped, setSwapped] = React.useState(false);
  /* The saved place being switched to, while its coverage is checked. */
  const [busy, setBusy] = React.useState<string | null>(null);

  /*
   * Every opening starts on the list.
   *
   * Reset as it opens, during the render, rather than in an effect or as
   * it closes: an effect would paint the old view for a frame first, and
   * resetting on close would swap the view under a sheet that is still
   * sliding away.
   */
  const [wasOpen, setWasOpen] = React.useState(sheetOpen);
  if (wasOpen !== sheetOpen) {
    setWasOpen(sheetOpen);
    if (sheetOpen) {
      setView(LIST);
      setSwapped(false);
      setBusy(null);
    }
  }

  /*
   * Once per visit, on the first page that needs a place, and
   * only after the page has rendered.
   *
   * The condition is deliberately narrow. A visitor who arrived
   * by QR code, followed a deep link, is signed in, or has a pin
   * on this device already has a place — asking them is noise.
   * Only somebody we genuinely cannot place sees this.
   */
  React.useEffect(() => {
    if (!autoOpen || !ready || asked || sheetOpen) return;
    if (place && step !== 'ip_city') return;
    const timer = setTimeout(() => openSheet(place ? 'ip_city' : 'none'), 400);
    return () => clearTimeout(timer);
  }, [autoOpen, ready, asked, sheetOpen, place, step, openSheet]);

  /* The sheet itself. Held in state, not a ref: it is mounted a moment
     after the picker opens, and what follows has to run once it is there. */
  const [content, setContent] = React.useState<HTMLDivElement | null>(null);
  const addRef = React.useRef<HTMLButtonElement>(null);
  /* Whatever had focus when the picker opened; focus goes back there. */
  const opener = React.useRef<HTMLElement | null>(null);
  const fromHeight = React.useRef<number | null>(null);
  const returnTo = React.useRef<string | null>(null);

  function go(next: View) {
    fromHeight.current = content?.offsetHeight ?? null;
    /* Back on the list, focus returns to the control that left it. */
    returnTo.current =
      next.name === 'list' ? (view.name === 'edit' ? view.place.id : ADD_BUTTON) : null;
    setSwapped(true);
    setView(next);
  }

  /*
   * One view for another.
   *
   * The list is as tall as its rows and the other two are tall sheets, so
   * the sheet changes height. It grows or settles to the new height rather
   * than jumping to it, which would move the header from under a finger.
   */
  useIsomorphicLayoutEffect(() => {
    if (!content) return;

    const from = fromHeight.current;
    fromHeight.current = null;
    if (from !== null && typeof content.animate === 'function' && !prefersReducedMotion()) {
      const to = content.offsetHeight;
      if (Math.abs(to - from) > 1) {
        content.animate([{ height: `${from}px` }, { height: `${to}px` }], {
          duration: 260,
          easing: EASE,
        });
      }
    }

    const target = returnTo.current;
    returnTo.current = null;
    if (target === null) return;
    const pencil = Array.from(content.querySelectorAll<HTMLElement>('[data-edit]')).find(
      (el) => el.dataset['edit'] === target,
    );
    (pencil ?? addRef.current ?? content).focus();
  }, [view, content]);

  /*
   * Room for the on-screen keyboard.
   *
   * A phone's keyboard covers the bottom of the screen without resizing
   * the page, so the last search results and the last fields would sit
   * behind it with nowhere to scroll to. How much it covers becomes the
   * space under the content.
   */
  React.useEffect(() => {
    const viewport = typeof window === 'undefined' ? null : window.visualViewport;
    if (!content || !viewport) return;
    const update = () => {
      const covered = Math.max(0, window.innerHeight - viewport.height - viewport.offsetTop);
      content.style.setProperty('--keyboard', `${Math.round(covered)}px`);
    };
    update();
    viewport.addEventListener('resize', update);
    viewport.addEventListener('scroll', update);
    return () => {
      viewport.removeEventListener('resize', update);
      viewport.removeEventListener('scroll', update);
    };
  }, [content]);

  /*
   * Pulled down by its top edge to close, on a phone.
   *
   * The sheet follows the finger and leaves on a flick or once it is a
   * third of the way down; anything less and it settles back. Written
   * straight to the element's transform, so nothing re-renders while a
   * finger is moving.
   */
  const drag = React.useRef<{ pointer: number; y: number; at: number; moved: number } | null>(null);

  function onDragStart(event: React.PointerEvent<HTMLDivElement>) {
    if (drag.current || !content || event.pointerType === 'mouse') return;
    if (!window.matchMedia('(max-width: 639.98px)').matches) return;
    if ((event.target as HTMLElement).closest('button')) return;
    drag.current = { pointer: event.pointerId, y: event.clientY, at: event.timeStamp, moved: 0 };
    event.currentTarget.setPointerCapture(event.pointerId);
    content.style.transition = '';
  }

  function onDragMove(event: React.PointerEvent<HTMLDivElement>) {
    const held = drag.current;
    if (!held || held.pointer !== event.pointerId || !content) return;
    held.moved = Math.max(0, event.clientY - held.y);
    content.style.transform = held.moved ? `translateY(${held.moved}px)` : '';
  }

  function onDragEnd(event: React.PointerEvent<HTMLDivElement>) {
    const held = drag.current;
    if (!held || held.pointer !== event.pointerId || !content) return;
    drag.current = null;

    const speed = held.moved / Math.max(event.timeStamp - held.at, 1);
    const far = held.moved > content.offsetHeight * 0.3;
    if (event.type !== 'pointercancel' && held.moved > 8 && (far || speed > 0.5)) {
      /* It leaves from where the finger let go: see `slide-out-bottom`. */
      closeSheet('dismissed');
      return;
    }
    if (!held.moved) return;

    const sheet = content;
    const settled = () => {
      sheet.style.transition = '';
      sheet.removeEventListener('transitionend', settled);
    };
    sheet.addEventListener('transitionend', settled);
    sheet.style.transition = `transform 240ms ${EASE}`;
    sheet.style.transform = '';
  }

  async function choose(target: SavedPlace) {
    if (busy !== null) return;
    setBusy(target.id);
    let cover: Partial<Place> = {};
    try {
      cover = (await actions.coverage(target.lat, target.lng)) as Partial<Place>;
    } catch {
      /* Still theirs to pick. What was on file for it stands until the
         next check. */
    }
    await setPlace({ ...target, ...cover }, target.deviceOnly ? 'device' : 'account');
    closeSheet('confirmed');
  }

  const now = describe(chip, place);
  const selected = selectedId(place, step, savedPlaces);
  /* The first time it is shown to somebody with no exact place yet, there
     is a plain way to say "not now". */
  const offerSkip = !asked && (chip === 'empty' || chip === 'city');

  return (
    <Dialog.Root
      open={sheetOpen}
      onOpenChange={(next) => {
        if (!next) closeSheet('dismissed');
      }}
    >
      <Dialog.Portal>
        <Dialog.Overlay className="bg-ink/70 data-[state=open]:animate-fade-in data-[state=closed]:animate-fade-out fixed inset-0 z-[60]" />
        <Dialog.Content
          ref={setContent}
          /* The title says what this is; there is no second line to point at. */
          aria-describedby={undefined}
          onOpenAutoFocus={() => {
            opener.current =
              document.activeElement instanceof HTMLElement ? document.activeElement : null;
          }}
          onCloseAutoFocus={(event) => {
            /* Opened without a trigger of its own, so focus is sent back by
               hand. A control that has since left the page is skipped. */
            event.preventDefault();
            const from = opener.current;
            opener.current = null;
            if (from?.isConnected) from.focus({ preventScroll: true });
          }}
          className={cx(
            'bg-bg text-page fixed inset-x-0 bottom-0 z-[60] flex max-h-[92dvh] flex-col overflow-hidden rounded-t-3xl border-t border-transparent',
            /* On the dark page the sheet is the page's own colour, so it
               gets an edge to read as a surface. */
            'dark:border-white/10',
            /* Focus rests on the sheet between views. It is not a control,
               so it takes no ring. */
            'focus-visible:ring-0 focus-visible:ring-offset-0',
            'data-[state=open]:animate-slide-in-bottom data-[state=closed]:animate-slide-out-bottom',
            'sm:bottom-auto sm:top-[12dvh] sm:mx-auto sm:max-h-[calc(88dvh_-_1.5rem)] sm:max-w-md sm:rounded-3xl sm:border',
            'sm:data-[state=open]:animate-pop-in sm:data-[state=closed]:animate-pop-out',
            /* Search results come and go as somebody types; a sheet as tall
               as its content would jump with every letter. */
            view.name !== 'list' && 'h-[92dvh] sm:h-[min(36rem,calc(88dvh_-_1.5rem))]',
          )}
        >
          {/* ------------------------------------------------------ header */}
          <div
            className="shrink-0 touch-none select-none sm:touch-auto"
            onPointerDown={onDragStart}
            onPointerMove={onDragMove}
            onPointerUp={onDragEnd}
            onPointerCancel={onDragEnd}
          >
            <span
              aria-hidden="true"
              className="bg-page/20 mx-auto mt-2.5 block h-1 w-10 rounded-full sm:hidden"
            />
            <div className="flex h-14 items-center gap-3 px-6 sm:mt-2">
              {view.name === 'list' ? null : (
                <button type="button" aria-label="Back" onClick={() => go(LIST)} className={ROUND}>
                  <ArrowLeft
                    className="h-5 w-5 rtl:-scale-x-100"
                    strokeWidth={1.75}
                    aria-hidden="true"
                  />
                </button>
              )}
              <Dialog.Title className="min-w-0 flex-1 truncate text-xl font-bold leading-7 tracking-tight">
                {TITLE[view.name]}
              </Dialog.Title>
              <Dialog.Close aria-label="Close" className={ROUND}>
                <X className="h-5 w-5" strokeWidth={1.75} aria-hidden="true" />
              </Dialog.Close>
            </div>
          </div>

          {/* -------------------------------------------------------- view */}
          <div
            key={view.name}
            className={cx(
              'min-h-0 flex-1 overflow-y-auto overscroll-contain px-6',
              swapped && 'animate-fade-in',
              view.name !== 'list' &&
                'pb-[calc(max(1.5rem,env(safe-area-inset-bottom))_+_var(--keyboard,0px))]',
            )}
          >
            {view.name === 'list' ? (
              <>
                <ul className="-mx-3 pb-4">
                  {/* The place in use when it is not one of the saved rows:
                      an estimated city, a host's QR card, or nothing yet. */}
                  {selected === null ? (
                    <li className="flex min-h-[4.25rem] items-center gap-3.5 px-3 py-2.5">
                      <MapPin className="h-6 w-6 shrink-0" strokeWidth={1.5} aria-hidden="true" />
                      <span className="min-w-0 flex-1">
                        <span className="block truncate text-[0.9375rem] leading-5">
                          <span className="font-bold">{now.name}</span>
                          {/* " (estimated)", said quietly: it is a guess. */}
                          {now.estimated ? (
                            <span className="text-muted-light font-medium">
                              {now.title.slice(now.name.length)}
                            </span>
                          ) : null}
                        </span>
                        <span className="text-muted-light mt-0.5 block truncate text-xs font-medium leading-4">
                          {now.hint}
                        </span>
                      </span>
                      {chip === 'empty' || now.estimated ? null : <Tick />}
                    </li>
                  ) : null}

                  {savedPlaces.map((saved) => {
                    const Icon = iconFor(saved.label);
                    return (
                      <li key={saved.id} className="flex items-center">
                        <button
                          type="button"
                          onClick={() => void choose(saved)}
                          aria-current={saved.id === selected ? 'true' : undefined}
                          className={cx(
                            'flex min-h-[4.25rem] min-w-0 flex-1 items-center gap-3.5 rounded-xl px-3 py-2.5 text-start',
                            ROW_GROUND,
                          )}
                        >
                          <Icon className="h-6 w-6 shrink-0" strokeWidth={1.5} aria-hidden="true" />
                          <span className="min-w-0 flex-1">
                            <span className="block truncate text-[0.9375rem] font-bold leading-5">
                              {saved.label}
                            </span>
                            <span className="text-muted-light mt-0.5 block truncate text-xs font-medium leading-4">
                              {addressOf(saved)}
                            </span>
                          </span>
                          {busy === saved.id ? (
                            <Loader2
                              className="text-muted-light h-5 w-5 shrink-0 animate-spin"
                              aria-hidden="true"
                            />
                          ) : saved.id === selected ? (
                            <Tick />
                          ) : null}
                        </button>
                        <span aria-hidden="true" className="bg-page-line mx-1 h-7 w-px shrink-0" />
                        <button
                          type="button"
                          data-edit={saved.id}
                          onClick={() => {
                            if (busy === null) go({ name: 'edit', place: saved });
                          }}
                          aria-label={`Edit ${saved.label}`}
                          className={cx(
                            'flex h-11 w-11 shrink-0 items-center justify-center rounded-full',
                            ROW_GROUND,
                          )}
                        >
                          <Pencil className="h-5 w-5" strokeWidth={1.5} aria-hidden="true" />
                        </button>
                      </li>
                    );
                  })}
                </ul>
                {/* A long list fades out under the button below, so it reads
                    as more to scroll rather than as the end. */}
                <div
                  aria-hidden="true"
                  className="from-bg pointer-events-none sticky bottom-0 -mt-4 h-4 bg-gradient-to-t"
                />
              </>
            ) : view.name === 'add' ? (
              <div className="pt-1">
                <Panel inline onDone={() => closeSheet('confirmed')} />
              </div>
            ) : (
              <>
                <ConfirmPin
                  mode="edit"
                  candidate={view.place}
                  onCancel={() => go(LIST)}
                  onConfirm={(finished) => {
                    updateSaved({ ...view.place, ...finished, id: view.place.id });
                    go(LIST);
                  }}
                />
                <Removal
                  onRemove={async () => {
                    try {
                      await forget(view.place.id);
                    } finally {
                      go(LIST);
                    }
                  }}
                />
              </>
            )}
          </div>

          {/* ------------------------------------------------------ footer */}
          {view.name === 'list' ? (
            <div
              className={cx(
                'shrink-0 px-6 pt-1',
                swapped && 'animate-fade-in',
                offerSkip
                  ? 'pb-[max(0.5rem,env(safe-area-inset-bottom))]'
                  : 'pb-[max(1.5rem,env(safe-area-inset-bottom))]',
              )}
            >
              <p className="text-muted-light text-center text-xs font-medium leading-[1.125rem]">
                We only keep the spot you confirm.{' '}
                <a href="/legal/privacy" className={LINK}>
                  How we use location
                </a>{' '}
                · {/* The published policy (apps/web/public/legal), in a new tab. */}
                <a
                  href="/legal/nexg-data-protection-policy.pdf"
                  target="_blank"
                  rel="noopener noreferrer"
                  className={LINK}
                >
                  Data protection (KDPA)
                </a>
              </p>

              {/* The one filled button on the list. */}
              <button
                ref={addRef}
                type="button"
                onClick={() => go(ADD)}
                className="bg-gold text-ink [@media(hover:hover)]:hover:bg-gold/90 mt-3 flex h-[3.25rem] w-full items-center justify-center gap-2 rounded-xl text-[0.9375rem] font-bold transition-[transform,background-color] duration-150 active:scale-[0.98]"
              >
                <Plus className="h-5 w-5" strokeWidth={2} aria-hidden="true" />
                Add a new address
              </button>

              {offerSkip ? (
                <button
                  type="button"
                  onClick={() => closeSheet('skipped')}
                  className="text-muted-light [@media(hover:hover)]:hover:text-page mx-auto mt-1 flex h-11 items-center rounded-lg px-4 text-sm font-bold transition-colors duration-150"
                >
                  Skip for now
                </button>
              ) : null}
            </div>
          ) : null}
        </Dialog.Content>
      </Dialog.Portal>
    </Dialog.Root>
  );
}

const LINK =
  'underline underline-offset-2 transition-colors duration-150 [@media(hover:hover)]:hover:text-page';

/** The gold tick on the place being delivered to. */
function Tick() {
  return (
    <span className="bg-gold text-ink flex h-[1.375rem] w-[1.375rem] shrink-0 items-center justify-center rounded-full">
      <Check className="h-3.5 w-3.5" strokeWidth={3} aria-hidden="true" />
    </span>
  );
}

/**
 * "Remove this address", and the question before it happens.
 *
 * Asked in place rather than in a second dialog over this one: the answer
 * sits where the request was made, and "Keep" is the one focus lands on.
 */
function Removal({ onRemove }: { onRemove: () => Promise<void> }) {
  const [asking, setAsking] = React.useState(false);
  const [working, setWorking] = React.useState(false);
  const entry = React.useRef<HTMLButtonElement>(null);
  const keep = React.useRef<HTMLButtonElement>(null);
  /* Focus follows the swap between the two, but is not taken on arrival. */
  const moved = React.useRef(false);

  React.useEffect(() => {
    if (!moved.current) return;
    (asking ? keep : entry).current?.focus();
  }, [asking]);

  const swap = (next: boolean) => {
    moved.current = true;
    setAsking(next);
  };

  if (!asking) {
    return (
      <button
        ref={entry}
        type="button"
        onClick={() => swap(true)}
        className={cx(
          '-mx-3 mt-3 flex min-h-12 w-[calc(100%+1.5rem)] items-center gap-3.5 rounded-xl px-3 text-start text-[0.9375rem] font-bold',
          ROW_GROUND,
        )}
      >
        <Trash2 className="h-6 w-6 shrink-0" strokeWidth={1.5} aria-hidden="true" />
        Remove this address
      </button>
    );
  }

  return (
    <div
      role="group"
      aria-labelledby="nexg-remove-address"
      className="border-page-line mt-4 rounded-2xl border p-4 dark:border-white/15"
    >
      <p id="nexg-remove-address" className="text-[0.9375rem] font-bold leading-5">
        Remove this address?
      </p>
      <div className="mt-3 flex gap-3">
        <button
          ref={keep}
          type="button"
          onClick={() => swap(false)}
          disabled={working}
          className="border-page dark:border-page/45 [@media(hover:hover)]:hover:bg-page/5 h-11 flex-1 rounded-xl border-[1.5px] text-[0.9375rem] font-bold transition-[transform,background-color] duration-150 active:scale-[0.98] disabled:opacity-50"
        >
          Keep
        </button>
        <button
          type="button"
          onClick={() => {
            setWorking(true);
            void onRemove();
          }}
          disabled={working}
          className="bg-danger [@media(hover:hover)]:hover:bg-danger/90 flex h-11 flex-1 items-center justify-center gap-2 rounded-xl text-[0.9375rem] font-bold text-white transition-[transform,background-color] duration-150 active:scale-[0.98] disabled:opacity-70"
        >
          {working ? <Loader2 className="h-4 w-4 animate-spin" aria-hidden="true" /> : null}
          Remove
        </button>
      </div>
    </div>
  );
}

function iconFor(label: string) {
  const name = label.trim().toLowerCase();
  return name.startsWith('home') ? Home : name.startsWith('work') ? Briefcase : MapPin;
}

/**
 * The line under a saved place's name: the flat and the street, or the
 * area when the street is all the name there is.
 */
function addressOf(saved: SavedPlace): string {
  const street =
    saved.address_line && saved.address_line !== saved.label ? saved.address_line : null;
  const area = [saved.zone, saved.city].filter(Boolean).join(', ');
  const line = [saved.unit_no, street ?? area].filter(Boolean).join(' · ');
  return line || (saved.deviceOnly ? 'On this device' : 'Saved');
}

/**
 * Which saved row is the place being delivered to, if any.
 *
 * One at most: two rows a few doors apart must not both carry the tick.
 * An estimated city is never one of them, however close it lands.
 */
function selectedId(place: Place | null, step: ResolutionStep, saved: SavedPlace[]): string | null {
  if (!place || step === 'ip_city') return null;
  let nearest: string | null = null;
  let within = 0.0005;
  for (const row of saved) {
    const off = Math.max(Math.abs(row.lat - place.lat), Math.abs(row.lng - place.lng));
    if (off < within) {
      within = off;
      nearest = row.id;
    }
  }
  return nearest;
}

function prefersReducedMotion(): boolean {
  return (
    typeof window !== 'undefined' && window.matchMedia('(prefers-reduced-motion: reduce)').matches
  );
}
