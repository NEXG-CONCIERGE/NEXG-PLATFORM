/*
 * On every response. Only the console may frame its own pages, so another site
 * cannot lay the sign-in or an approve button under a fake page (clickjacking).
 */
const SECURITY_HEADERS = [
  { key: 'X-Frame-Options', value: 'SAMEORIGIN' },
  { key: 'Content-Security-Policy', value: "frame-ancestors 'self'" },
  { key: 'X-Content-Type-Options', value: 'nosniff' },
  { key: 'Referrer-Policy', value: 'strict-origin-when-cross-origin' },
];

/** @type {import('next').NextConfig} */
const nextConfig = {
  reactStrictMode: true,
  poweredByHeader: false,
  async headers() {
    return [{ source: '/:path*', headers: SECURITY_HEADERS }];
  },
  /*
   * Separate output directories for dev and build. They share `.next` by
   * default, so running `pnpm build` while a dev server is up wipes the
   * chunks that server is still serving — the page then renders with no CSS
   * at all, which looks like a styling bug rather than a clobbered directory.
   */
  distDir: process.env.NODE_ENV === 'development' ? '.next-dev' : '.next',
  // The workspace packages ship TypeScript source rather than a build output.
  transpilePackages: [
    '@nexg/ui',
    '@nexg/db',
    '@nexg/contracts',
    '@nexg/booking-config',
    '@nexg/merchant-agreement',
  ],
  eslint: {
    // `pnpm lint` runs ESLint as its own CI step; do not run it twice.
    ignoreDuringBuilds: true,
  },
  /*
   * Serve images as they are: Vercel's /_next/image optimizer answers
   * "402 OPTIMIZED_IMAGE_REQUEST_PAYMENT_REQUIRED" since the Hobby plan's
   * quota ran out (2026-11-25), which broke the console logo.
   */
  images: { unoptimized: true },
  experimental: {
    optimizePackageImports: ['lucide-react'],
    /*
     * A page the sidebar loaded ahead of a click (components/nav-link.tsx) may
     * be shown for 30 seconds, not Next's default five minutes: the console
     * shows live operations, and the click follows the preload by a second.
     */
    staleTimes: { static: 30 },
  },
  /*
   * The support desk was called `Concierge desk` and lived at /concierge.
   * Permanent, because the old path is not coming back: `concierge` is the
   * name the orders domain will want.
   */
  async redirects() {
    return [{ source: '/concierge', destination: '/support', permanent: true }];
  },
};

export default nextConfig;
