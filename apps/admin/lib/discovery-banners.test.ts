import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

import { describe, expect, it } from 'vitest';

import {
  bannerImageUrl,
  bannerState,
  DISCOVERY_CATEGORIES,
  fromNairobiInput,
  tagLabel,
  toNairobiInput,
} from './discovery-banners';

const navigation = JSON.parse(
  readFileSync(
    fileURLToPath(
      new URL('../../../discovery/docs/discovery/MASTER_NAVIGATION.json', import.meta.url),
    ),
    'utf8',
  ),
) as { categories: { discovery_key: string; category: string }[] };

describe('Discovery banners', () => {
  it("lists Discovery's categories by Discovery id, in its order", () => {
    expect(DISCOVERY_CATEGORIES).toEqual(
      navigation.categories.map((c) => ({ id: c.discovery_key, label: c.category })),
    );
  });

  it('finds an uploaded picture in Storage and a built-in one on the website', () => {
    expect(
      bannerImageUrl(
        { image_path: 'a.webp', builtin_image: '01-x.webp' },
        'https://p.supabase.co/',
      ),
    ).toBe('https://p.supabase.co/storage/v1/object/public/discovery-banners/a.webp');
    expect(
      bannerImageUrl({ image_path: null, builtin_image: '01-x.webp' }, 'https://p.supabase.co'),
    ).toMatch(/\/discover\/assets\/homepage-features\/01-x\.webp$/);
  });

  it('says whether a banner shows now', () => {
    const now = new Date('2026-12-01T12:00:00Z');
    const base = { is_active: true, starts_at: null, ends_at: null };
    expect(bannerState(base, now)).toBe('live');
    expect(bannerState({ ...base, is_active: false }, now)).toBe('off');
    expect(bannerState({ ...base, starts_at: '2026-12-02T00:00:00Z' }, now)).toBe('scheduled');
    expect(bannerState({ ...base, ends_at: '2026-12-01T11:59:00Z' }, now)).toBe('ended');
  });

  it('reads and writes dates in Nairobi time', () => {
    expect(toNairobiInput('2026-12-01T09:30:00.000Z')).toBe('2026-12-01T12:30');
    expect(fromNairobiInput('2026-12-01T12:30')).toBe('2026-12-01T09:30:00.000Z');
    expect(fromNairobiInput('')).toBeNull();
    expect(toNairobiInput(null)).toBe('');
  });

  it('labels the card tag as Discovery does', () => {
    expect(tagLabel('restaurants-food')).toBe('Food & Restaurant');
  });
});
