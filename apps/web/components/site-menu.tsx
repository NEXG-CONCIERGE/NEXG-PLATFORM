'use client';

import * as Dialog from '@radix-ui/react-dialog';
import { describe as describePlace, useLocation } from '@nexg/location';
import { cn } from '@nexg/ui';
import {
  ArrowRight,
  Briefcase,
  Home,
  Bike,
  Instagram,
  Facebook,
  Linkedin,
  MapPin,
  Store,
  X,
} from 'lucide-react';
import Link from 'next/link';
import { usePathname } from 'next/navigation';
import * as React from 'react';

import { LazySocialSignIn } from '@/components/auth/social-sign-in-lazy';
import { DEFAULT_LOCALE, translator, type Locale } from '@/lib/i18n/dictionaries';

import { Logo } from './logo';
import { LanguageFlag } from './preferences/flags';
import { CurrencyPill, LanguagePill } from './preferences/preference-selects';

/**
 * The menu from the `MenuOpen` artboard.
 *
 * Measured off the artboard rather than approximated: the panel is 480px on a
 * cream (#F6F3EC) ground with 36px gutters, the deliver-to card is white, the
 * partner block is ink (#141414) with gold icon tiles, and the primary button
 * is gold (#D2AF26). Nav labels were ~26px ExtraBold on a 61px row pitch; they are now 20px
 * on a 52px pitch, smaller than the artboard by request.
 *
 * Copy is from the artboard and is signed off (ground rule 6).
 */

const SECTIONS = [
  /* Explore is left out of the menu; the page itself stays. */
  /*
   * Discovery. The /discover page mounts a separate app (discovery/) under the site
   * header, so its row loads it in full rather than through the router: Discovery's
   * stylesheet is then in place before it renders.
   */
  {
    number: '01',
    key: 'nav.discovery',
    href: '/discover',
    noteKey: null,
    note: null,
    live: false,
    fullLoad: true,
  },
  {
    number: '02',
    key: 'nav.experience',
    href: '/experience',
    noteKey: 'nav.experience.note',
    note: null,
    live: false,
  },
  {
    number: '03',
    key: 'nav.stays',
    href: '/stays',
    noteKey: 'nav.stays.note',
    note: null,
    live: false,
  },
] as const;

const PARTNER_LINKS = [
  { key: 'nav.hosts', noteKey: 'nav.hosts.note', href: '/hosts', icon: Home },
  { key: 'nav.riders', noteKey: 'nav.riders.note', href: '/riders', icon: Bike },
  { key: 'nav.merchants', noteKey: 'nav.merchants.note', href: '/merchants', icon: Store },
  { key: 'nav.careers', noteKey: 'nav.careers.note', href: '/careers', icon: Briefcase },
] as const;

/** The X (Twitter) mark. Lucide has no X logo, and its `X` is the close icon. */
function XLogo({ className }: { className?: string }) {
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true" fill="currentColor" className={className}>
      <path d="M18.244 2.25h3.308l-7.227 8.26 8.502 11.24H16.17l-5.214-6.817L4.99 21.75H1.68l7.73-8.835L1.254 2.25H8.08l4.713 6.231zm-1.161 17.52h1.833L7.084 4.126H5.117z" />
    </svg>
  );
}

/* NexG's own accounts only. Add a network here only when NexG has an account on it. */
const SOCIALS = [
  { label: 'Facebook', href: 'https://web.facebook.com/share/1C8dtH1oGw/', icon: Facebook },
  {
    label: 'Instagram',
    href: 'https://www.instagram.com/nexg_app?exln=NGs1eXBoZWxjZDg0',
    icon: Instagram,
  },
  {
    label: 'LinkedIn',
    href: 'https://www.linkedin.com/in/nexgenius-concierge-325066437?utm_source=share_via&utm_content=profile&utm_medium=member_ios',
    icon: Linkedin,
  },
  { label: 'X', href: 'https://x.com/nexgconcierge', icon: XLogo },
] as const;

/** A menu row's link: a plain link for a page outside the Next.js app (`fullLoad`), else the router's. */
function MenuLink({
  fullLoad = false,
  children,
  ...props
}: React.ComponentProps<'a'> & { href: string; fullLoad?: boolean }) {
  return fullLoad ? <a {...props}>{children}</a> : <Link {...props}>{children}</Link>;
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

  /*
   * The same store the header chip reads.
   *
   * This card was drawn from the artboard and left inert, with
   * "[Your hotel], Westlands · Nairobi" hard-coded and a Change
   * that did nothing. On a phone the menu is where most people
   * will look for the address, so it was the one place showing a
   * delivery location that could not be true.
   */
  const { place, chip, openSheet } = useLocation();
  const deliverTo = describePlace(chip, place);

  return (
    <Dialog.Root open={open} onOpenChange={setOpen}>
      <Dialog.Trigger asChild>{children}</Dialog.Trigger>
      <Dialog.Portal>
        <Dialog.Overlay className="bg-ink/50 data-[state=open]:animate-fade-in fixed inset-0 z-40" />
        <Dialog.Content
          className={cn(
            'bg-bg shadow-panel fixed inset-y-0 right-0 z-50 flex w-full flex-col sm:max-w-[30rem]',
            'focus:outline-none',
            'data-[state=open]:animate-slide-in-right data-[state=closed]:animate-slide-out-right',
          )}
        >
          <Dialog.Title className="sr-only">Menu</Dialog.Title>

          {/* ------------------------------------------------------- header */}
          <header className="border-border/70 flex items-center justify-between border-b px-5 py-3.5 sm:px-9 sm:py-5">
            <span className="flex items-center gap-3">
              <Logo className="h-11" themed />
              <span className="text-micro text-muted-light font-bold uppercase">Menu</span>
            </span>
            <Dialog.Close
              aria-label="Close menu"
              className="bg-ink hover:bg-ink/90 focus-visible:ring-gold flex h-11 w-11 items-center justify-center rounded-xl text-white transition-colors focus-visible:outline-none focus-visible:ring-2"
            >
              <X className="h-5 w-5" aria-hidden="true" />
            </Dialog.Close>
          </header>

          <div className="flex-1 overflow-y-auto overscroll-contain px-5 py-4 sm:px-9 sm:py-5">
            {/*
             * Tapping anywhere on this opens the same sheet the
             * header chip opens — and closes the menu first,
             * because the sheet would otherwise open behind it.
             */}
            <button
              type="button"
              onClick={() => {
                close();
                /* After the menu's close animation, so the sheet
                   does not fight it for focus. */
                setTimeout(() => openSheet('menu'), 120);
              }}
              className="bg-surface focus-visible:ring-gold flex w-full items-center gap-3 rounded-xl px-4 py-3 text-left transition-colors hover:bg-white focus-visible:outline-none focus-visible:ring-2"
            >
              <span className="relative shrink-0">
                <MapPin className="text-muted-light h-4 w-4" aria-hidden="true" />
                {/* Precision, not coverage: gold until a pin is
                    confirmed, which is the same rule the header
                    chip follows. */}
                <span
                  aria-hidden="true"
                  className={cn(
                    'ring-surface absolute -right-1 -top-1 h-2 w-2 rounded-full ring-2',
                    chip === 'empty' || chip === 'city' || chip === 'unlaunched'
                      ? 'bg-gold'
                      : 'bg-success',
                  )}
                />
              </span>
              <span className="min-w-0 flex-1">
                <span className="text-micro text-muted-light block font-bold uppercase">
                  Deliver to
                </span>
                <span className="text-ink block truncate text-sm font-bold">{deliverTo.title}</span>
                <span className="text-muted-light block truncate text-xs font-semibold">
                  {deliverTo.hint}
                </span>
              </span>
              <span className="text-ink shrink-0 text-sm font-bold">
                {chip === 'empty' ? 'Set' : 'Change'}
              </span>
            </button>

            {/* --------------------------------------------------------- nav */}
            <nav aria-label="Main" className="mt-5">
              <ul>
                {SECTIONS.map((section) => (
                  <li key={section.key} className="border-border/70 border-b last:border-0">
                    {/*
                     * Rows grow with their label. A fixed row height let
                     * a long label that wrapped on a phone ("Customize
                     * your experience") run over the rows either side.
                     * On a phone the note goes under the label rather
                     * than beside it, where it squeezed the label into
                     * three lines.
                     */}
                    <MenuLink
                      href={section.href}
                      fullLoad={'fullLoad' in section && section.fullLoad}
                      onClick={close}
                      className="focus-visible:ring-gold hover:text-gold-text flex min-h-[3rem] items-center gap-3 py-2.5 transition-colors focus-visible:outline-none focus-visible:ring-2 sm:min-h-[3.25rem] sm:gap-4"
                    >
                      <span className="text-gold-text w-6 shrink-0 self-start pt-1 text-[0.6875rem] font-bold sm:self-center sm:pt-0 sm:text-xs">
                        {section.number}
                      </span>
                      <span className="flex min-w-0 flex-1 flex-col gap-1 sm:flex-row sm:items-center sm:gap-4">
                        <span className="flex-1 text-base font-bold leading-snug tracking-tight sm:text-xl sm:font-extrabold sm:leading-none">
                          {t(section.key)}
                        </span>
                        {(section.noteKey || section.note) && (
                          <span className="text-muted-light flex shrink-0 items-center gap-1.5 text-xs">
                            {section.live && (
                              <span
                                aria-hidden="true"
                                className="bg-gold h-1.5 w-1.5 rounded-full"
                              />
                            )}
                            {section.noteKey ? t(section.noteKey) : section.note}
                          </span>
                        )}
                      </span>
                    </MenuLink>
                  </li>
                ))}
              </ul>
            </nav>

            {quickLink && (
              <Link
                href={quickLink.href}
                onClick={close}
                className="bg-gold text-ink hover:bg-gold/90 focus-visible:ring-gold mt-5 flex min-h-12 items-center justify-between gap-3 rounded-xl px-4 text-sm font-extrabold transition-colors focus-visible:outline-none focus-visible:ring-2"
              >
                {quickLink.label}
                <ArrowRight className="h-4 w-4 shrink-0" aria-hidden="true" />
              </Link>
            )}

            {/* ----------------------------------------------- partner block */}
            <div className="bg-ink mt-5 rounded-2xl px-4 py-4">
              <p className="text-micro text-gold font-bold uppercase">Partner with us</p>
              <ul className="mt-2">
                {PARTNER_LINKS.map((link) => {
                  const Icon = link.icon;
                  return (
                    <li key={link.key} className="border-b border-white/10 last:border-0">
                      <Link
                        href={link.href}
                        onClick={close}
                        className="focus-visible:ring-gold flex min-h-[3.55rem] items-center gap-3 py-2.5 focus-visible:outline-none focus-visible:ring-2"
                      >
                        <span
                          aria-hidden="true"
                          className="bg-gold text-ink flex h-[2.125rem] w-[2.125rem] shrink-0 items-center justify-center rounded-[0.625rem]"
                        >
                          <Icon className="h-4 w-4" />
                        </span>
                        {/* Stacked on a phone, side by side from sm up. */}
                        <span className="flex min-w-0 flex-1 flex-col sm:flex-row sm:items-center sm:gap-3">
                          <span className="flex-1 text-sm font-extrabold leading-snug text-white sm:text-[0.9375rem]">
                            {t(link.key)}
                          </span>
                          <span className="text-xs leading-snug text-white/50 sm:shrink-0">
                            {t(link.noteKey)}
                          </span>
                        </span>
                      </Link>
                    </li>
                  );
                })}
              </ul>
            </div>
          </div>

          {/* ------------------------------------------------------- footer */}
          {/* The bottom padding clears a phone's home indicator. */}
          <footer className="border-border/70 bg-bg border-t px-5 pb-[max(0.75rem,env(safe-area-inset-bottom))] pt-3 sm:px-9 sm:py-4">
            {/* Google sign-in; it shows only while the provider is switched on. */}
            <div className="[&:not(:empty)]:mb-3">
              <LazySocialSignIn next={pathname ?? undefined} label={null} />
            </div>
            <div className="flex gap-3">
              <Link
                href="/sign-in"
                onClick={close}
                className="bg-gold text-ink hover:bg-gold/90 focus-visible:ring-gold flex h-11 flex-1 items-center justify-center rounded-xl text-[0.9375rem] font-bold transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-offset-2 sm:h-12"
              >
                Sign in
              </Link>
              <Link
                href="/sign-in"
                onClick={close}
                className="border-ink text-ink hover:bg-ink/5 focus-visible:ring-gold flex h-11 flex-1 items-center justify-center rounded-xl border-[1.5px] text-[0.9375rem] font-bold transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-offset-2 sm:h-12"
              >
                Create account
              </Link>
            </div>

            <div className="mt-3 flex flex-wrap items-center gap-2">
              {/* Dropdowns, the same two as the header's globe (owner, 22 Nov 2026). */}
              <LanguagePill
                locale={locale}
                label={t('prefs.language')}
                icon={<LanguageFlag locale={locale} className="!h-3 !w-[1.125rem]" />}
              />
              <CurrencyPill label={t('prefs.currency')} />

              <ul className="ml-auto flex items-center gap-1.5 sm:gap-2">
                {SOCIALS.map((social) => {
                  const Icon = social.icon;
                  return (
                    <li key={social.label}>
                      <a
                        href={social.href}
                        aria-label={social.label}
                        target="_blank"
                        rel="noreferrer noopener"
                        className="bg-surface text-muted hover:text-ink focus-visible:ring-gold flex h-8 w-8 items-center justify-center rounded-full transition-colors focus-visible:outline-none focus-visible:ring-2"
                      >
                        <Icon className="h-3.5 w-3.5" />
                      </a>
                    </li>
                  );
                })}
              </ul>
            </div>
          </footer>
        </Dialog.Content>
      </Dialog.Portal>
    </Dialog.Root>
  );
}
