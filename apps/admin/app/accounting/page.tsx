import { BookOpen } from 'lucide-react';
import type { Metadata } from 'next';
import Link from 'next/link';
import { redirect } from 'next/navigation';

import { ConsoleShell } from '@/components/console-shell';
import { AccountingWorkspace } from '@/components/accounting-workspace';
import { PageHeader } from '@/components/portal/kit';
import { accountingMounts } from '@/lib/accounting-mounts';
import { requireStaff } from '@/lib/staff';

export const metadata: Metadata = { title: 'Accounting' };
export const dynamic = 'force-dynamic';

export default async function AccountingPage({
  searchParams,
}: {
  searchParams?: { example?: string };
}) {
  const staff = await requireStaff();
  if (!staff.accountingAccess) redirect('/?denied=accounting');
  const example = searchParams?.example === 'orders';
  const mount = accountingMounts[example ? 'example' : 'books'];
  return (
    <ConsoleShell staff={staff}>
      <PageHeader
        icon={BookOpen}
        title={example ? 'Order settlement example' : 'Accounting'}
        subtitle={
          example
            ? 'Explore a sample order in a separate demonstration book.'
            : staff.accountingAccess === 'full'
              ? 'Manage the company books, documents and financial reports.'
              : 'View company books, documents and financial reports.'
        }
        actions={
          <Link
            className="rounded-lg border border-white/40 px-4 py-2 text-sm font-semibold text-white hover:bg-white/10"
            href={example ? '/accounting' : '/accounting?example=orders'}
          >
            {example ? 'Back to company books' : 'Order settlement example'}
          </Link>
        }
      />
      <AccountingWorkspace
        key={mount.path}
        src={mount.path + mount.landing}
        title={example ? 'Aureus order settlement example' : 'Aureus Accounting workspace'}
      />
    </ConsoleShell>
  );
}
