export {
  FINANCE_PHONE_PLACEHOLDER,
  NEXG_DOCUMENT_COMPANY,
  VERIFY_BASE_URL,
  documentCompany,
  verifyUrl,
  type DocumentCompany,
} from './company';
export type { IconName } from './icons';
export type { RenderedDocument } from './kit';
export { renderReceipt, type ReceiptDocument } from './receipt';
export { renderReport, type ReportDocument, type ReportLine } from './report';
export { renderSettlement, type SettlementDocument } from './settlement';
export {
  renderTaxInvoice,
  type TaxInvoiceDocument,
  type TaxInvoiceLine,
  type TaxInvoiceVatRate,
} from './tax-invoice';
export { renderTableReport, type TableCell, type TableReportDocument } from './table-report';
export {
  renderExpenseReport,
  type ExpenseReportCategory,
  type ExpenseReportDocument,
  type ExpenseReportItem,
} from './expense-report';
