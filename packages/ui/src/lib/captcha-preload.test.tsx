import { renderToStaticMarkup } from 'react-dom/server';
import { afterEach, describe, expect, it, vi } from 'vitest';

async function markup() {
  vi.resetModules();
  const { CaptchaPreload } = await import('./captcha-preload');
  const { CAPTCHA_SCRIPT_SRC } = await import('./captcha');
  return { html: renderToStaticMarkup(<CaptchaPreload />), src: CAPTCHA_SCRIPT_SRC };
}

describe('CaptchaPreload', () => {
  afterEach(() => vi.unstubAllEnvs());

  it('asks the browser for the same script the check loads later', async () => {
    vi.stubEnv('NEXT_PUBLIC_TURNSTILE_SITE_KEY', 'site-key');
    const { html, src } = await markup();
    expect(html).toContain('rel="preload"');
    expect(html).toContain('as="script"');
    expect(html).toContain(`href="${src}"`);
    expect(html).toContain('rel="preconnect" href="https://challenges.cloudflare.com"');
  });

  it('adds nothing where Turnstile is not configured', async () => {
    vi.stubEnv('NEXT_PUBLIC_TURNSTILE_SITE_KEY', '');
    expect((await markup()).html).toBe('');
  });
});
