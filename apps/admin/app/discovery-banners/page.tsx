import type { Metadata } from 'next';

import { ConsoleHeader } from '@/components/console-header';
import { ConsoleShell } from '@/components/console-shell';
import { BannerManager } from '@/components/discovery-banners/banner-manager';
import { bannerImageUrl, type BannerRow } from '@/lib/discovery-banners';
import { requireModule, requireStaff } from '@/lib/staff';
import { createClient } from '@/lib/supabase/server';

export const metadata: Metadata = { title: 'Discovery banners' };
export const dynamic = 'force-dynamic';

/**
 * Marketing → Discovery banners: the cards in the carousel at the top of the Discovery page.
 * Everyone with the featured module sees them; full access changes them
 * (authz.can_edit_discovery_banners: Growth, Finance, super admins).
 */
export default async function DiscoveryBannersPage() {
  const staff = await requireStaff();
  const access = requireModule(staff, 'featured');
  const canEdit = staff.isSuperAdmin || access.level === 'full';
  const supabase = createClient();

  const { data, error } = await supabase
    .from('discovery_banner')
    .select(
      'id, slug, title, description, action_label, accent, category_ids, image_path, builtin_image, sort, is_active, starts_at, ends_at, updated_at',
    )
    .order('sort')
    .order('created_at');
  if (error) throw new Error(`Could not load the Discovery banners: ${error.message}`);

  const supabaseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL ?? '';
  const banners = (data as BannerRow[]).map((banner) => ({
    ...banner,
    image_url: bannerImageUrl(banner, supabaseUrl),
  }));
  const live = banners.filter((b) => b.is_active).length;

  return (
    <ConsoleShell staff={staff} current="/discovery-banners">
      <ConsoleHeader
        title="Discovery banners"
        breadcrumb={`${banners.length} banners · ${live} switched on · the carousel at the top of the Discovery page`}
      />
      <main className="px-4 py-6 sm:px-8">
        <BannerManager banners={banners} canEdit={canEdit} />
      </main>
    </ConsoleShell>
  );
}
