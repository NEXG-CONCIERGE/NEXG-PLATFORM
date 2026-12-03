'use client';

import { cn } from '@nexg/ui';
import { ChevronDown, Loader2 } from 'lucide-react';
import { usePathname, useRouter } from 'next/navigation';
import * as React from 'react';

import { setLocale } from '@/app/consent-actions';
import { notifyPreferencesUpdated } from '@/components/consent/personalized-chrome';
import { setDisplayCurrency, useDisplayCurrency } from '@/lib/currency/client';
import { CURRENCIES } from '@/lib/currency/money';
import { AUTHORED_LOCALES, dirFor, localeName } from '@/lib/i18n/dictionaries';

/** The language part of a tag, as the lists use it: `pt-BR` → `pt`. */
export const baseLocale = (locale: string) => locale.toLowerCase().split('-')[0] ?? locale;

/**
 * Switching language, the same way everywhere it is offered (header panel,
 * menu): the server action sets the cookie, the page takes the new lang and
 * direction at once, and the server render follows.
 */
export function useLanguageChoice(locale: string) {
  const router = useRouter();
  const pathname = usePathname();
  const [busy, setBusy] = React.useState<string | null>(null);

  const choose = async (option: string) => {
    if (option === baseLocale(locale)) return;
    setBusy(option);
    await setLocale(option);
    setBusy(null);
    document.documentElement.lang = option;
    document.documentElement.dir = dirFor(option);
    notifyPreferencesUpdated();
    if (pathname === '/' || pathname === '/localized-home') router.replace('/');
    router.refresh();
  };

  return { busy, choose };
}

/** The selected value for a language list: the visitor's, or English. */
export function languageValue(locale: string): string {
  const base = baseLocale(locale);
  return (AUTHORED_LOCALES as readonly string[]).includes(base) ? base : 'en';
}

/*
 * One of the menu's two chips: what is chosen, and a chevron.
 *
 * The control is a native <select> lying invisible over the chip, so it
 * takes the tap and the keyboard, a screen reader hears a select, and a
 * phone opens its own picker, which is the easiest list to use one-handed.
 * What shows is the chip under it: a list's own text cannot be sized or
 * weighted the same in every browser, and at the size a chip wants, iOS
 * zooms the page in when a select is tapped.
 *
 * The chip sits on the menu's ground, so its colours are the page's, set
 * by hand; the list it opens is given a ground and a text colour for each
 * theme, so it is never light text on a light list.
 */
const pillSelect =
  'peer absolute inset-0 h-full w-full cursor-pointer appearance-none rounded-full text-base opacity-0 disabled:cursor-default [&>option]:bg-white [&>option]:text-ink dark:[&>option]:bg-night dark:[&>option]:text-page';

const pillFace =
  'border-page-line text-page pointer-events-none inline-flex h-10 items-center gap-1.5 whitespace-nowrap rounded-full border bg-white pe-3 ps-4 text-sm font-bold transition-colors duration-150 dark:border-white/15 dark:bg-white/[0.04] [@media(hover:hover)]:peer-hover:border-ink/40 dark:[@media(hover:hover)]:peer-hover:border-white/40 peer-focus-visible:ring-gold peer-focus-visible:ring-offset-bg peer-focus-visible:ring-2 peer-focus-visible:ring-offset-2 peer-disabled:opacity-60';

function Pill({
  children,
  shown,
  lang,
  busy,
}: {
  /** The <select>. It comes first, so the chip can follow its hover and focus. */
  children: React.ReactNode;
  /** What the chip reads. */
  shown: string;
  lang?: string;
  busy?: boolean;
}) {
  return (
    <span className="relative inline-flex min-w-0">
      {children}
      <span aria-hidden="true" className={cn(pillFace, 'min-w-0')}>
        <span lang={lang} className="truncate">
          {shown}
        </span>
        {busy ? (
          <Loader2 className="text-page-muted h-4 w-4 animate-spin" />
        ) : (
          <ChevronDown className="text-page-muted h-4 w-4" strokeWidth={2} />
        )}
      </span>
    </span>
  );
}

export function LanguagePill({ locale, label }: { locale: string; label: string }) {
  const { busy, choose } = useLanguageChoice(locale);
  const value = languageValue(locale);
  return (
    <Pill shown={localeName(value)} lang={value} busy={busy !== null}>
      <select
        aria-label={label}
        value={value}
        disabled={busy !== null}
        onChange={(event) => void choose(event.target.value)}
        className={pillSelect}
      >
        {AUTHORED_LOCALES.map((option) => (
          <option key={option} value={option} lang={option}>
            {localeName(option)}
          </option>
        ))}
      </select>
    </Pill>
  );
}

/** Every currency by code and name, for a dropdown. */
export function CurrencyOptions() {
  return (
    <>
      {CURRENCIES.map((option) => (
        <option key={option.code} value={option.code}>
          {option.code} · {option.name}
        </option>
      ))}
    </>
  );
}

/* The chip reads just the code ("KES"); the list it opens names each one. */
export function CurrencyPill({ label }: { label: string }) {
  const { currency } = useDisplayCurrency();
  return (
    <Pill shown={currency}>
      <select
        aria-label={label}
        value={currency}
        onChange={(event) => setDisplayCurrency(event.target.value)}
        className={pillSelect}
      >
        <CurrencyOptions />
      </select>
    </Pill>
  );
}
