/**
 * nexgapp.com addresses are NexG work logins. They sign in to the console at
 * control.nexgapp.com and nowhere else: never as a customer, merchant, host
 * or rider (owner's rule, 30 Nov 2026). The database enforces the same rule
 * (20270350000100, 20270351000100); these checks give the clear message first.
 */
export function isNexgWorkEmail(email: string | null | undefined): boolean {
  return /@nexgapp\.com\s*$/i.test(email ?? '');
}

export const NEXG_WORK_EMAIL_MESSAGE =
  'nexgapp.com emails are NexG staff logins and sign in to the console at control.nexgapp.com, not here.';

export const NEXG_WORK_BUSINESS_MESSAGE =
  "nexgapp.com emails are NexG staff logins and sign in to the console at control.nexgapp.com. Use the business owner's own email.";
