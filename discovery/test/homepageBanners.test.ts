import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { bannerRowsToFeatures, fillCarousel } from '../src/data/homepageBanners';

// The banner cards staff manage in the console (discovery_banner, 20270374000100). These checks need no images.
const ORIGIN = 'https://project.supabase.co';
const BUILTIN = { '06-mobility-transfers.webp': '/discover/assets/homepage-features/06-mobility-transfers.webp' };
const UPLOAD = '0f8fad5b-d9cb-469f-a165-70867728950e.webp';

const row = (overrides: Record<string, unknown> = {}) => ({
  id: 'b1', title: ' Your next trip, sorted ', description: 'Find an easy way there.', action_label: 'Plan your next trip',
  accent: '#75d6e4', category_ids: ['vehicle-rentals', 'airport-transfers'], image_path: null,
  builtin_image: '06-mobility-transfers.webp', ...overrides,
});

test('a banner row becomes a card with its category, related categories and picture', () => {
  const [card] = bannerRowsToFeatures([row()], ORIGIN, BUILTIN);
  assert.ok(card);
  assert.equal(card.title, 'Your next trip, sorted');
  assert.equal(card.action, 'Plan your next trip');
  assert.equal(card.category.id, 'vehicle-rentals');
  assert.deepEqual(card.relatedCategories.map((category) => category.id), ['airport-transfers']);
  assert.equal(card.image, BUILTIN['06-mobility-transfers.webp']);
});

test('an uploaded picture is read from the public bucket and wins over a built-in one', () => {
  const [card] = bannerRowsToFeatures([row({ image_path: UPLOAD })], ORIGIN, BUILTIN);
  assert.equal(card?.image, `${ORIGIN}/storage/v1/object/public/discovery-banners/${UPLOAD}`);
});

test('rows Discovery cannot show are left out', () => {
  const cards = bannerRowsToFeatures([
    row({ id: 'unknown-category', category_ids: ['not-a-category'] }),
    row({ id: 'no-picture', builtin_image: 'missing.webp' }),
    row({ id: 'odd-path', image_path: '../secret.webp', builtin_image: null }),
    row({ id: 'bad-colour', accent: 'red' }),
    row({ id: 'no-title', title: '  ' }),
    row({ id: 'no-categories', category_ids: [] }),
    null,
    row({ id: 'kept', category_ids: ['travel-tours', 'not-a-category'] }),
  ], ORIGIN, BUILTIN);
  assert.deepEqual(cards.map((card) => card.id), ['kept']);
  assert.deepEqual(cards[0]?.relatedCategories, [], 'an unknown related category is dropped, not the card');
  assert.deepEqual(bannerRowsToFeatures({ message: 'error' }, ORIGIN, BUILTIN), []);
});

test('with fewer than three cards the carousel repeats them under their own ids', () => {
  const cards = bannerRowsToFeatures([row({ id: 'a' }), row({ id: 'b' })], ORIGIN, BUILTIN);
  assert.deepEqual(fillCarousel(cards).map((card) => card.id), ['a', 'b', 'a~1']);
  assert.deepEqual(fillCarousel(cards.slice(0, 1)).map((card) => card.id), ['a', 'a~1', 'a~2']);
  assert.deepEqual(fillCarousel([]), []);
});

test('the seed migration and the built-in list agree on every card', () => {
  const sql = readFileSync('../supabase/migrations/20270374000100_discovery_banners.sql', 'utf8');
  const source = readFileSync('src/data/homepageFeatures.ts', 'utf8');
  const seededSlugs = [...sql.matchAll(/\('([a-z-]+)', '[^']+',\s*\n/g)].map((match) => match[1]);
  const builtinIds = [...source.matchAll(/^\s+id: '([a-z-]+)',$/gm)].map((match) => match[1]);
  assert.equal(seededSlugs.length, 10);
  assert.deepEqual([...seededSlugs].sort(), [...builtinIds].sort());
  for (const file of sql.matchAll(/'(\d\d-[a-z-]+\.webp)'/g)) assert.ok(source.includes(`'${file[1]}'`), `${file[1]} is shipped with Discovery`);
});
