import { expect, test } from '@playwright/test';

/**
 * The consent rule, proven rather than asserted.
 *
 * One sentence of the spec is load-bearing for the whole
 * feature: the browser's geolocation API is called **only**
 * inside the click handler of "Use my current location". Never
 * on load, never on a route change, never on scroll, never on a
 * timer, never because a modal opened — with one exception, tested
 * below: a phone whose visitor has already granted permission is
 * read once on open. A granted permission cannot prompt, so it
 * cannot be punished.
 *
 * It is not a privacy nicety. Chrome degrades and then
 * auto-blocks geolocation prompts that arrive without a user
 * gesture, and a Block is close to permanent — most people never
 * find the padlock menu. Getting this wrong once costs the
 * ability to ask at all, for everybody, from then on.
 *
 * A code review cannot keep that true, because the natural thing
 * to write when a page needs a location is to ask for one. So a
 * spy goes in before any script runs, every public route is
 * loaded, and the build fails if anything touched the API.
 */

const PUBLIC_ROUTES = [
  '/',
  '/discover',
  '/ask',
  '/help',
  '/careers',
  '/merchants',
  '/riders',
  '/hosts',
  '/stays',
  '/experience',
  '/legal/privacy',
  '/sign-in',
];

/**
 * Installed with `addInitScript`, so it is in place before any
 * application code runs on the page — including anything that
 * might fire during hydration.
 */
const SPY = `
  window.__geoCalls = [];
  if (navigator.geolocation) {
    const real = navigator.geolocation;
    const record = (kind) => (...args) => {
      window.__geoCalls.push({ kind, stack: new Error().stack });
      return kind === 'watchPosition' ? 0 : undefined;
    };
    Object.defineProperty(navigator, 'geolocation', {
      configurable: true,
      get: () => ({
        getCurrentPosition: record('getCurrentPosition'),
        watchPosition: record('watchPosition'),
        clearWatch: () => {},
      }),
    });
  }
`;

test.describe('location is never read without a gesture', () => {
  for (const route of PUBLIC_ROUTES) {
    test(`${route} does not ask for location on load`, async ({ page }) => {
      await page.addInitScript(SPY);
      await page.goto(route);
      /* Long enough to cover hydration, the sheet's own delay,
         and any effect that runs a beat late. A timer-triggered
         prompt is exactly the bug this is looking for. */
      await page.waitForTimeout(3000);

      const calls = await page.evaluate(
        () => (window as unknown as { __geoCalls: { kind: string }[] }).__geoCalls,
      );
      expect(
        calls,
        `${route} touched navigator.geolocation with no user gesture. ` +
          'That is the one thing the location layer must never do: browsers punish it permanently.',
      ).toEqual([]);
    });
  }

  test('scrolling and navigating do not ask either', async ({ page }) => {
    await page.addInitScript(SPY);
    await page.goto('/');
    await page.mouse.wheel(0, 2000);
    await page.waitForTimeout(500);
    await page.goto('/help');
    await page.waitForTimeout(1500);

    const calls = await page.evaluate(
      () => (window as unknown as { __geoCalls: { kind: string }[] }).__geoCalls,
    );
    expect(calls).toEqual([]);
  });

  test('opening the sheet does not ask — only the button does', async ({ page }) => {
    await page.addInitScript(SPY);
    await page.goto('/help');
    await page.waitForTimeout(3000);

    /* Since 14 Nov 2026 (c59a5f3) the sheet never opens by itself, so
       open it the way a visitor does, from the Deliver to chip. That
       must not be enough to prompt: the visitor has to press the
       button having read what it does. */
    await page
      .getByRole('banner')
      .getByRole('button', { name: /deliver to/i })
      .click();
    const picker = page.getByRole('dialog', { name: /delivery address/i });
    await expect(picker).toBeVisible();

    /* The search and the button that reads a position are one step in,
       behind "Add a new address". Getting there must not ask either. */
    await picker.getByRole('button', { name: /add a new address/i }).click();
    const sheet = page.getByRole('dialog', { name: /add a new address/i });
    await expect(sheet).toBeVisible();
    await page.waitForTimeout(500);

    const before = await page.evaluate(
      () => (window as unknown as { __geoCalls: unknown[] }).__geoCalls.length,
    );
    expect(before).toBe(0);

    /* Scoped to the dialog. The homepage hero offers the same
       thing, and an unscoped match picks whichever is first in
       the DOM — which is behind the modal and not clickable. */
    await sheet
      .getByRole('button', { name: /use my current location/i })
      .first()
      .click();
    await page.waitForTimeout(500);

    const after = await page.evaluate(
      () => (window as unknown as { __geoCalls: { kind: string }[] }).__geoCalls,
    );
    /* And now exactly one read, of a position, not a watch. */
    expect(after).toHaveLength(1);
    expect(after[0]!.kind).toBe('getCurrentPosition');
  });

  /*
   * The one read without a tap. A phone whose visitor has already
   * allowed location is placed where they are standing when the site
   * opens — a granted permission cannot prompt, so this cannot be
   * punished. A laptop is not: its fix is a Wi-Fi guess, not a door.
   */
  test('a phone that already allowed location is read once on open', async ({ page }, info) => {
    test.skip(!info.project.name.includes('mobile'), 'Phones only.');
    await page.context().grantPermissions(['geolocation']);
    await page.addInitScript(SPY);
    await page.goto('/');
    await page.waitForTimeout(3000);

    const calls = await page.evaluate(
      () => (window as unknown as { __geoCalls: { kind: string }[] }).__geoCalls,
    );
    expect(calls).toHaveLength(1);
    expect(calls[0]!.kind).toBe('getCurrentPosition');
  });

  test('a laptop that already allowed location is not read on open', async ({ page }, info) => {
    test.skip(info.project.name.includes('mobile'), 'Desktops only.');
    await page.context().grantPermissions(['geolocation']);
    await page.addInitScript(SPY);
    await page.goto('/');
    await page.waitForTimeout(3000);

    const calls = await page.evaluate(
      () => (window as unknown as { __geoCalls: unknown[] }).__geoCalls,
    );
    expect(calls).toEqual([]);
  });

  test('a place picked by hand this visit is not overridden by GPS', async ({ page }, info) => {
    test.skip(!info.project.name.includes('mobile'), 'Phones only.');
    await page.context().grantPermissions(['geolocation']);
    await page.addInitScript(SPY);
    await page.addInitScript(() => sessionStorage.setItem('nexg.loc.manual', '1'));
    await page.goto('/');
    await page.waitForTimeout(3000);

    const calls = await page.evaluate(
      () => (window as unknown as { __geoCalls: unknown[] }).__geoCalls,
    );
    expect(calls).toEqual([]);
  });

  test('nothing anywhere starts a watchPosition', async ({ page }) => {
    await page.addInitScript(SPY);
    await page.goto('/help');
    await page.waitForTimeout(2000);

    const watches = await page.evaluate(() =>
      (window as unknown as { __geoCalls: { kind: string }[] }).__geoCalls.filter(
        (c) => c.kind === 'watchPosition',
      ),
    );
    /* A watch is a location history. Nothing on a public page
       needs one — the guest is choosing a delivery address, not
       being followed. */
    expect(watches).toEqual([]);
  });
});

test.describe('a guessed city is never presented as an address', () => {
  /*
   * This shipped broken and only production found it. The hero
   * field guarded on `coverage`, which looked right — and
   * Nairobi's own IP coordinate falls inside a live zone, so an
   * IP guess comes back `covered` and filled the box with
   * "Nairobi (estimated)". Pre-filled, so most people
   * would have sent it.
   *
   * It cannot reproduce in development, because the edge headers
   * that produce an ip_city step do not exist locally. So the
   * state is seeded directly.
   */
  test('"Where are you staying?" stays empty on an IP-guessed city', async ({ page }) => {
    await page.addInitScript(() => {
      sessionStorage.setItem('nexg.loc.asked', '1');
      localStorage.setItem(
        'nexg.loc.current',
        JSON.stringify({
          step: 'ip_city',
          place: {
            label: 'Nairobi (estimated)',
            city: 'Nairobi',
            lat: -1.2921,
            lng: 36.8219,
            /* Covered on purpose — that is the trap. */
            coverage: 'covered',
            zone: 'CBD',
            source: 'ip_city',
          },
        }),
      );
    });
    await page.goto('/ask');
    await page.waitForTimeout(2500);

    await expect(
      page.locator('#staying_at'),
      'A city worked out from the connection is not an address, and a pre-filled field is one most people will send.',
    ).toHaveValue('');
  });

  test('a confirmed pin does fill it', async ({ page }) => {
    await page.addInitScript(() => {
      sessionStorage.setItem('nexg.loc.asked', '1');
      localStorage.setItem(
        'nexg.loc.current',
        JSON.stringify({
          step: 'device',
          place: {
            label: 'Home',
            address_line: 'Riverside Drive',
            lat: -1.285,
            lng: 36.7825,
            coverage: 'covered',
            zone: 'Kilimani',
            source: 'gps',
          },
        }),
      );
    });
    await page.goto('/ask');
    await page.waitForTimeout(2500);
    await expect(page.locator('#staying_at')).not.toHaveValue('');
  });
});

/**
 * Pages that sell nothing carry no shop controls: sign-in, and the legal
 * pages, which have their own header (owner, 21 Nov 2026: the location
 * banner and cart bar covered the text).
 */
const WITHOUT_SHOP_CHROME = ['/sign-in', '/legal/privacy'];

test.describe('the chip is on every public page', () => {
  for (const route of PUBLIC_ROUTES.filter((r) => !WITHOUT_SHOP_CHROME.includes(r))) {
    test(`${route} renders the Deliver to chip`, async ({ page }) => {
      await page.goto(route);
      await page.waitForTimeout(1500);
      /* Two in the DOM — one for wide screens, one for phones —
         and at least one visible at any viewport. */
      const chips = page.getByRole('button', { name: /deliver to/i });
      expect(await chips.count()).toBeGreaterThan(0);
    });
  }
});

test.describe('the legal pages carry no shop controls', () => {
  for (const route of ['/legal', '/legal/privacy']) {
    test(`${route} has no Deliver to chip and no cart bar`, async ({ page }) => {
      await page.goto(route);
      await page.waitForTimeout(1500);
      await expect(page.getByRole('button', { name: /deliver to/i })).toHaveCount(0);
      await expect(page.getByText(/view cart/i)).toHaveCount(0);
      await expect(page.getByRole('heading', { level: 1 })).toBeVisible();
    });
  }
});
