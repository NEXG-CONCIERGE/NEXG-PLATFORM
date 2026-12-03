'use client';

import * as Dialog from '@radix-ui/react-dialog';
import { describe as describePlace, useLocation } from '@nexg/location';
import { cn } from '@nexg/ui';
import { ArrowRight, Bike, Briefcase, ChevronRight, Home, MapPin, Store, X } from 'lucide-react';
import Link from 'next/link';
import { usePathname } from 'next/navigation';
import * as React from 'react';

import { DEFAULT_LOCALE, translator, type Locale } from '@/lib/i18n/dictionaries';
import { createClient } from '@/lib/supabase/client';

import { CurrencyPill, LanguagePill } from './preferences/preference-selects';

/**
 * The site menu (owner, 3 Dec 2026: the redesign that replaced the
 * `MenuOpen` artboard's menu).
 *
 * A 400px panel on the page's own ground with 24px gutters, read from the
 * top: language and currency and the close button; where an order is
 * going; the three sections; the ways to work with NexG; and, pinned to
 * the bottom edge, the account buttons. One filled button, no logo, no
 * numbered rows, no cards: the hierarchy is carried by type and space.
 * The social links are in the page footer (components/social-links.tsx).
 *
 * Wording is signed off (ground rule 6).
 */

const SECTIONS = [
  /* Explore is left out of the menu; the page itself stays. */
  /*
   * Discovery. The /discover page mounts a separate app (discovery/) under the site
   * header, so its row loads it in full rather than through the router: Discovery's
   * stylesheet is then in place before it renders.
   */
  { key: 'nav.discovery', href: '/discover', noteKey: null, fullLoad: true },
  { key: 'nav.experience', href: '/experience', noteKey: 'nav.experience.note', fullLoad: false },
  { key: 'nav.stays', href: '/stays', noteKey: 'nav.stays.note', fullLoad: false },
] as const;

const PARTNER_LINKS = [
  { key: 'nav.hosts', href: '/hosts', icon: Home },
  { key: 'nav.riders', href: '/riders', icon: Bike },
  { key: 'nav.merchants', href: '/merchants', icon: Store },
  { key: 'nav.careers', href: '/careers', icon: Briefcase },
] as const;

/* A row's hover and press ground: a soft box 12px wider than the text each
   side, so the words keep the gutter. Hover only where a pointer hovers; on
   a phone it would stick after the tap. */
const ROW =
  'rounded-xl px-3 transition-colors duration-150 active:bg-page/10 [@media(hover:hover)]:hover:bg-page/5';

/* The menu sits on the page's ground, so a control drawn on it takes the
   page's colours by hand: inside a white box the theme leaves text dark. */
const ROUND =
  'tap-area border-page-line text-page flex h-10 w-10 shrink-0 items-center justify-center rounded-full border bg-white transition-[transform,border-color] duration-150 active:scale-[0.96] dark:border-white/15 dark:bg-white/[0.04] [@media(hover:hover)]:hover:border-ink/40 dark:[@media(hover:hover)]:hover:border-white/40';

const BUTTON =
  'flex min-h-12 min-w-fit items-center justify-center whitespace-nowrap rounded-xl px-4 text-[0.9375rem] font-bold transition-[transform,background-color] duration-150 active:scale-[0.98]';
const GOLD = cn(BUTTON, 'bg-gold text-ink [@media(hover:hover)]:hover:bg-gold/90');
const OUTLINE = cn(
  BUTTON,
  'border-page dark:border-page/45 [@media(hover:hover)]:hover:bg-page/5 border-[1.5px]',
);

/** A menu row's link: a plain link for a page outside the Next.js app (`fullLoad`), else the router's. */
function MenuLink({
  fullLoad = false,
  children,
  ...props
}: React.ComponentProps<'a'> & { href: string; fullLoad?: boolean }) {
  return fullLoad ? <a {...props}>{children}</a> : <Link {...props}>{children}</Link>;
}

/**
 * Whether somebody is signed in, read in the browser as the header's
 * account button reads it, so the pages stay cacheable. Signed out until
 * it is known, and signed out where there is no session to read.
 */
function useSignedIn(): boolean {
  const [signedIn, setSignedIn] = React.useState(false);

  React.useEffect(() => {
    let live = true;
    let stop: (() => void) | undefined;
    const apply = (user: { is_anonymous?: boolean } | null | undefined) => {
      if (live) setSignedIn(Boolean(user && !user.is_anonymous));
    };
    try {
      const supabase = createClient();
      void supabase.auth.getSession().then(
        ({ data }) => apply(data.session?.user),
        () => undefined,
      );
      const { data } = supabase.auth.onAuthStateChange((_event, session) => apply(session?.user));
      stop = () => data.subscription.unsubscribe();
    } catch {
      /* Nothing to read a session from: the menu offers sign-in. */
    }
    return () => {
      live = false;
      stop?.();
    };
  }, []);

  return signedIn;
}

export function SiteMenu({
  children,
  locale = DEFAULT_LOCALE,
  quickLink,
}: {
  children: React.ReactNode;
  locale?: Locale;
  quickLink?: { label: string; href: string };
}) {
  const t = translator(locale);

  const [open, setOpen] = React.useState(false);
  const close = () => setOpen(false);
  const pathname = usePathname();
  const partnerId = React.useId();
  const signedIn = useSignedIn();

  /*
   * The same store the header chip reads, and the same address picker.
   *
   * On a phone the menu is where most people look for the address, so the
   * row shows the place the rest of the site is using and opens the picker
   * that changes it.
   */
  const { place, chip, sheetOpen, openSheet } = useLocation();
  const where = describePlace(chip, place);

  const trigger = React.useRef<HTMLButtonElement>(null);
  const closeButton = React.useRef<HTMLButtonElement>(null);
  /* True from the moment the location row hands over to the address picker
     until that picker has closed again. */
  const handedOver = React.useRef(false);

  /* The picker took the menu's place, so when it closes there is no row to
     go back to: focus returns to the button that opened the menu. */
  React.useEffect(() => {
    if (!handedOver.current || sheetOpen) return;
    handedOver.current = false;
    trigger.current?.focus({ preventScroll: true });
  }, [sheetOpen]);

  return (
    <Dialog.Root open={open} onOpenChange={setOpen}>
      <Dialog.Trigger asChild ref={trigger}>
        {children}
      </Dialog.Trigger>
      <Dialog.Portal>
        <Dialog.Overlay className="bg-ink/70 data-[state=open]:animate-fade-in data-[state=closed]:animate-fade-out fixed inset-0 z-50" />
        <Dialog.Content
          /* The title says what this is; there is no second line to point at. */
          aria-describedby={undefined}
          onOpenAutoFocus={(event) => {
            /* The first control is the language list. Focus starts on Close
               instead, so a stray key press never changes the language. */
            event.preventDefault();
            closeButton.current?.focus();
          }}
          onCloseAutoFocus={(event) => {
            /* The address picker has focus now; leave it there. */
            if (handedOver.current) event.preventDefault();
          }}
          className={cn(
            'bg-bg text-page shadow-panel fixed inset-y-0 right-0 z-50 flex w-full flex-col sm:max-w-[25rem]',
            /* On the dark page the panel is the page's own colour, so it
               gets an edge to read as a panel. */
            'dark:border-s dark:border-white/[0.08]',
            'focus-visible:ring-0 focus-visible:ring-offset-0',
            'data-[state=open]:animate-slide-in-right data-[state=closed]:animate-slide-out-right',
          )}
        >
          <Dialog.Title className="sr-only">Menu</Dialog.Title>

          {/* ------------------------------------------------------ top bar */}
          <div className="flex h-14 shrink-0 items-center gap-2 px-6">
            {/* Dropdowns, the same two as the header's globe (owner, 22 Nov 2026). */}
            <LanguagePill locale={locale} label={t('prefs.language')} />
            <CurrencyPill label={t('prefs.currency')} />
            <Dialog.Close
              ref={closeButton}
              aria-label="Close menu"
              className={cn(ROUND, 'ms-auto')}
            >
              <X className="h-5 w-5" strokeWidth={1.75} aria-hidden="true" />
            </Dialog.Close>
          </div>

          <div className="min-h-0 flex-1 overflow-y-auto overscroll-contain px-6 pb-6">
            {/* ------------------------------------------------- location */}
            {/*
             * The address picker takes the menu's place: the menu slides
             * away as the picker arrives, so there is one thing on screen
             * to answer, not a sheet stacked on a panel.
             */}
            <button
              type="button"
              aria-haspopup="dialog"
              aria-label={`Deliver to ${where.title}. Change the delivery location.`}
              onClick={() => {
                handedOver.current = true;
                close();
                openSheet('menu');
              }}
              className={cn(
                ROW,
                '-mx-3 mt-1 flex min-h-16 w-[calc(100%+1.5rem)] items-center gap-3.5 py-2.5 text-start',
              )}
            >
              <MapPin className="h-6 w-6 shrink-0" strokeWidth={1.5} aria-hidden="true" />
              <span className="min-w-0 flex-1">
                <span className="block text-[0.9375rem] leading-5">
                  <span className="font-bold">{where.name}</span>
                  {/* " (estimated)", said quietly: it is a guess. */}
                  {where.estimated ? (
                    <span className="text-muted-light font-medium">
                      {where.title.slice(where.name.length)}
                    </span>
                  ) : null}
                </span>
                <span className="text-muted-light mt-0.5 block text-xs font-medium leading-4">
                  {where.hint}
                </span>
              </span>
              <ChevronRight
                className="text-muted-light h-[1.125rem] w-[1.125rem] shrink-0 rtl:-scale-x-100"
                strokeWidth={1.75}
                aria-hidden="true"
              />
            </button>
            <div aria-hidden="true" className="bg-page-line h-px" />

            {/* ------------------------------------------------------ nav */}
            <nav aria-label="Main" className="mt-3">
              <ul className="-mx-3">
                {SECTIONS.map((section) => {
                  const here =
                    pathname === section.href || pathname?.startsWith(`${section.href}/`);
                  return (
                    <li key={section.key}>
                      {/* Rows grow with their words: a long label or tagline
                          in another language wraps rather than being cut. */}
                      <MenuLink
                        href={section.href}
                        fullLoad={section.fullLoad}
                        onClick={close}
                        aria-current={here ? 'page' : undefined}
                        className={cn(
                          ROW,
                          'flex flex-col justify-center py-2',
                          section.noteKey ? 'min-h-[3.75rem]' : 'min-h-11',
                        )}
                      >
                        <span className="text-xl font-bold leading-7 tracking-[-0.02em]">
                          {t(section.key)}
                        </span>
                        {section.noteKey ? (
                          <span className="text-muted-light text-xs font-medium leading-4">
                            {t(section.noteKey)}
                          </span>
                        ) : null}
                      </MenuLink>
                    </li>
                  );
                })}
              </ul>
            </nav>

            {quickLink ? (
              <Link
                href={quickLink.href}
                onClick={close}
                className={cn(OUTLINE, 'mt-4 justify-between gap-3 whitespace-normal py-2')}
              >
                {quickLink.label}
                <ArrowRight
                  className="h-4 w-4 shrink-0 rtl:-scale-x-100"
                  strokeWidth={2}
                  aria-hidden="true"
                />
              </Link>
            ) : null}

            {/* ------------------------------------------- partner with us */}
            <p id={partnerId} className="text-micro text-muted-light mt-5 font-bold uppercase">
              {t('footer.partner')}
            </p>
            <ul aria-labelledby={partnerId} className="-mx-3 mt-1">
              {PARTNER_LINKS.map((link) => {
                const Icon = link.icon;
                return (
                  <li key={link.key}>
                    <Link
                      href={link.href}
                      onClick={close}
                      className={cn(ROW, 'flex min-h-12 items-center gap-3.5 py-2')}
                    >
                      {/* In the location pin's 24px column, so every row's
                          words start on the same line. */}
                      <span className="flex w-6 shrink-0 justify-center">
                        <Icon
                          className="h-[1.375rem] w-[1.375rem]"
                          strokeWidth={1.5}
                          aria-hidden="true"
                        />
                      </span>
                      <span className="min-w-0 flex-1 text-[0.9375rem] font-bold leading-5">
                        {t(link.key)}
                      </span>
                      <ChevronRight
                        className="text-muted-light h-4 w-4 shrink-0 rtl:-scale-x-100"
                        strokeWidth={1.75}
                        aria-hidden="true"
                      />
                    </Link>
                  </li>
                );
              })}
            </ul>

            {/* On a short screen the list runs under the buttons below; it
                fades out there, so it reads as more to scroll. */}
            <div
              aria-hidden="true"
              className="from-bg pointer-events-none sticky bottom-0 -mb-6 h-6 bg-gradient-to-t"
            />
          </div>

          {/* ------------------------------------------------------ account */}
          {/* Pinned, so signing in is one tap from anywhere in the menu. The
              bottom padding clears a phone's home indicator. */}
          <div className="border-page-line shrink-0 border-t px-6 pb-[max(0.75rem,env(safe-area-inset-bottom))] pt-3">
            {signedIn ? (
              <Link href="/account" onClick={close} className={GOLD}>
                My account
              </Link>
            ) : (
              /* Side by side; one above the other where the words of a
                 longer language would not fit on a small phone. */
              <div className="flex flex-wrap gap-3">
                <Link href="/sign-in" onClick={close} className={cn(GOLD, 'flex-1')}>
                  {t('nav.signIn')}
                </Link>
                <Link href="/sign-up" onClick={close} className={cn(OUTLINE, 'flex-1')}>
                  {t('nav.createAccount')}
                </Link>
              </div>
            )}
          </div>
        </Dialog.Content>
      </Dialog.Portal>
    </Dialog.Root>
  );
}
