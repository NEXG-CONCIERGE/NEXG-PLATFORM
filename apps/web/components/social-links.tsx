import { Facebook, Instagram, Linkedin } from 'lucide-react';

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

/**
 * NexG's social accounts, as a row of round links on the dark footer.
 *
 * They were in the site menu until 3 Dec 2026 (owner): a menu is for
 * getting around the site, and these leave it. The footer is where a
 * visitor looks for them.
 */
export function SocialLinks() {
  return (
    <ul className="flex items-center gap-2.5">
      {SOCIALS.map((social) => {
        const Icon = social.icon;
        return (
          <li key={social.label}>
            <a
              href={social.href}
              aria-label={`NexG on ${social.label}`}
              target="_blank"
              rel="noreferrer noopener"
              className="focus-visible:ring-gold flex h-10 w-10 items-center justify-center rounded-full border border-white/15 bg-white/[0.04] text-white/80 transition-colors duration-150 hover:bg-white/[0.08] hover:text-white focus-visible:outline-none focus-visible:ring-2"
            >
              <Icon className="h-[1.125rem] w-[1.125rem]" aria-hidden="true" />
            </a>
          </li>
        );
      })}
    </ul>
  );
}
