export const accountingMounts = {
  books: {
    path: '/accounting/workspace',
    landing: '/admin/accounting/overview',
    upstream: 'https://booking.nexgapp.com/aureus-accounting/',
    session: 'nexg_aureus_session',
    xsrf: 'nexg_aureus_xsrf',
  },
  example: {
    path: '/accounting/example-workspace',
    landing: '/admin/accounting/order-settlements',
    upstream: 'https://booking.nexgapp.com/aureus-accounting-demo/',
    session: 'nexg_aureus_demo_session',
    xsrf: 'nexg_aureus_demo_xsrf',
  },
} as const;

export type AccountingBook = keyof typeof accountingMounts;
