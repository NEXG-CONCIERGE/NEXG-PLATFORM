export type AccountingAccess = 'full' | 'view';

/** A company-wide ledger requires Finance access on the same unexpired, all-cities grant. */
export function accountingAccessFor(
  grants: { city_id: string | null; expires_at: string | null; role: { key: string } | null }[],
  matrix: { module_key: string; role_key: string; level: string }[],
  now = Date.now(),
): AccountingAccess | null {
  const roles = new Set(
    grants.flatMap((grant) =>
      grant.city_id === null &&
      grant.role &&
      (grant.expires_at === null || Date.parse(grant.expires_at) > now)
        ? [grant.role.key]
        : [],
    ),
  );
  const levels = matrix.filter((row) => row.module_key === 'finance' && roles.has(row.role_key));
  if (levels.some((row) => row.level === 'full')) return 'full';
  return levels.some((row) => row.level === 'view') ? 'view' : null;
}
