import { useEffect, useState } from 'react';
import { BANNER_COLUMNS, bannerRowsToFeatures, fillCarousel, type HomepageFeature } from '../data/homepageBanners';
import { builtinBannerImages, homepageFeatures as fallbackFeatures } from '../data/homepageFeatures';
import { supabaseSettings } from '../providers/supabaseSettings';

/** The last banners read, so a returning visitor sees them at once while they are read again. */
const CACHE_KEY = 'nexg.discovery.banners.v1';
const READ_TIMEOUT_MS = 6000;

type Read = { origin: string; rows: unknown };

let pending: Promise<Read | undefined> | undefined;

/** One read per page load, with the public key only (as the Supabase provider reads). */
function readBanners(env: ImportMetaEnv = import.meta.env): Promise<Read | undefined> {
  return pending ??= (async () => {
    let settings: ReturnType<typeof supabaseSettings>;
    try { settings = supabaseSettings(env.VITE_SUPABASE_URL, env.VITE_SUPABASE_ANON_KEY); } catch { return undefined; }
    const url = new URL('/rest/v1/discovery_banner', settings.origin);
    url.searchParams.set('select', BANNER_COLUMNS);
    url.searchParams.set('order', 'sort.asc,created_at.asc');
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), READ_TIMEOUT_MS);
    try {
      const response = await fetch(url.href, { headers: { apikey: settings.anonKey, Accept: 'application/json' }, signal: controller.signal });
      if (!response.ok) return undefined;
      const read = { origin: settings.origin, rows: await response.json() as unknown };
      try { localStorage.setItem(CACHE_KEY, JSON.stringify(read)); } catch { /* storage full or blocked */ }
      return read;
    } catch {
      return undefined;
    } finally {
      clearTimeout(timer);
    }
  })();
}

function cards(read: Read | undefined): HomepageFeature[] | undefined {
  if (!read || typeof read.origin !== 'string') return undefined;
  const features = bannerRowsToFeatures(read.rows, read.origin, builtinBannerImages);
  return features.length ? fillCarousel(features) : undefined;
}

function cached(): HomepageFeature[] | undefined {
  try {
    const raw = localStorage.getItem(CACHE_KEY);
    return raw ? cards(JSON.parse(raw) as Read) : undefined;
  } catch {
    return undefined;
  }
}

/**
 * The carousel's cards: the banners staff manage in the console, or the built-in ten when they can't be read or
 * none are on. Undefined only while a first-time visitor's read is under way.
 */
export function useHomepageFeatures(): HomepageFeature[] | undefined {
  const [features, setFeatures] = useState<HomepageFeature[] | undefined>(cached);
  useEffect(() => {
    let live = true;
    void readBanners().then((read) => { if (live) setFeatures(cards(read) ?? fallbackFeatures); });
    return () => { live = false; };
  }, []);
  return features;
}
