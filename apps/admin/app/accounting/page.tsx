import { BookOpen } from 'lucide-react';
import type { Metadata } from 'next';
import { redirect } from 'next/navigation';

import { ConsoleShell } from '@/components/console-shell';
import { AccountingWorkspace } from '@/components/accounting-workspace';
import { PageHeader } from '@/components/portal/kit';
import { requireStaff } from '@/lib/staff';

export const metadata: Metadata = { title: 'Accounting' };
export const dynamic = 'force-dynamic';

export default async function AccountingPage() {
  const staff = await requireStaff();
  if (!staff.accountingAccess) redirect('/?denied=accounting');
  return (
    <ConsoleShell staff={staff}>
      <PageHeader
        icon={BookOpen}
        title="Accounting"
        subtitle={
          staff.accountingAccess === 'full'
            ? 'Manage the company books, documents and financial reports.'
            : 'View company books, documents and financial reports.'
        }
      />
      <AccountingWorkspace />
    </ConsoleShell>
  );
}
