/** The staff sidebar and the embedded Filament panel use the same destinations. */
export const accountingSections: ReadonlyArray<{
  tab: string;
  label: string;
  slug: string;
  fullOnly?: boolean;
}> = [
  { tab: 'overview', label: 'Overview', slug: 'overview' },
  { tab: 'customers', label: 'Customers', slug: 'customers' },
  { tab: 'vendors', label: 'Vendors', slug: 'vendors' },
  { tab: 'general-ledger', label: 'General ledger', slug: 'accounting' },
  { tab: 'reporting', label: 'Reporting', slug: 'reporting' },
  { tab: 'configurations', label: 'Configurations', slug: 'configurations' },
  { tab: 'settings', label: 'Settings', slug: 'settings', fullOnly: true },
  { tab: 'order-settlements', label: 'Orders and merchant settlements', slug: 'order-settlements' },
];
