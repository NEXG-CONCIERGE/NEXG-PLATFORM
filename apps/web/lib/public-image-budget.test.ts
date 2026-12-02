import { readdirSync, statSync } from 'node:fs';
import { extname, join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';

import { describe, expect, it } from 'vitest';

/*
 * Images in public/ reach the browser exactly as they are stored: the image
 * optimizer is off (next.config.mjs, `images.unoptimized`). On 1 Dec 2026 the
 * Merchants page was shipping seven photos of about 1 MB each and every page
 * a 204 kB logo; on a slow line the page's scripts queued behind them and the
 * registration form took over half a minute to appear.
 *
 * So a picture is saved at the size it is shown, and this test keeps it that
 * way. Resize the file (about 1,100 px wide for a card, 1,400 px for a wide
 * panel, 400 px tall for the logo) rather than raising the limit.
 */
const LIMIT_KB = 400;
const RASTER = new Set(['.png', '.jpg', '.jpeg', '.webp', '.avif', '.gif']);
const apps = fileURLToPath(new URL('../..', import.meta.url));

function images(dir: string): string[] {
  return readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
    const path = join(dir, entry.name);
    if (entry.isDirectory()) {
      // Discovery's own build output, written at build time.
      return entry.name === 'discover' ? [] : images(path);
    }
    return RASTER.has(extname(entry.name).toLowerCase()) ? [path] : [];
  });
}

describe('images served from public/', () => {
  it.each(['web', 'admin', 'api'])('%s keeps every picture under the limit', (app) => {
    const tooHeavy = images(join(apps, app, 'public'))
      .map((path) => ({ path, kb: Math.round(statSync(path).size / 1024) }))
      .filter(({ kb }) => kb > LIMIT_KB)
      .map(({ path, kb }) => `${relative(apps, path)} is ${kb} kB`);
    expect(tooHeavy, `resize these to under ${LIMIT_KB} kB`).toEqual([]);
  });
});
