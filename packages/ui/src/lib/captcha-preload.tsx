import { CAPTCHA_SCRIPT_SRC, captchaSiteKey } from './captcha';

/**
 * Starts downloading Cloudflare's Turnstile script with the page.
 *
 * The check itself runs once the form is on screen (useEarlyCaptcha), and it
 * needs this script first. Fetched only then, the script started loading
 * after the page's own code had arrived and run: on a first visit from
 * Nairobi that was 4.8 seconds in, and the check was ready at about 6.8
 * (measured on the console's sign-in page, 1 Dec 2026). With these two hints
 * the browser fetches it alongside the page, so it is waiting when the form
 * asks for it.
 *
 * Put it on any page that opens with a sign-in or sign-up form. It renders
 * nothing visible, and nothing at all where Turnstile is not configured.
 */
export function CaptchaPreload() {
  if (!captchaSiteKey()) return null;
  return (
    <>
      <link rel="preconnect" href={new URL(CAPTCHA_SCRIPT_SRC).origin} />
      <link rel="preload" as="script" href={CAPTCHA_SCRIPT_SRC} />
    </>
  );
}
