/**
 * One Excel workbook with everything in the current business, one sheet per kind of record.
 * The Items and Parties sheets use exactly the import template's headers, so the same file can be imported back
 * (or into another account); the other sheets are for other apps and for reading.
 * Money is in rupees. Items "Opening stock" holds the stock on hand now; Parties "Opening balance" holds what is owed now.
 */
const { writeXlsx } = require('../utils/xlsx');
const { ITEM_SELECT, itemJson } = require('./itemQueries');
const { PARTY_SELECT, partyJson } = require('./partyQueries');

const rs = (p) => Math.round(Number(p || 0)) / 100;
const CAP = 50000;
const d = (v) => (v ? String(v).slice(0, 10) : '');

async function build(db, business) {
  const id = business.id;
  const q = async (sql, params = [id]) => (await db.query(sql, params)).rows;

  const items = (await q(`${ITEM_SELECT} WHERE i.business_id = $1 AND i.is_active ORDER BY lower(i.name) LIMIT ${CAP}`)).map(itemJson);
  const parties = (await q(`${PARTY_SELECT} WHERE p.business_id = $1 AND p.is_active ORDER BY lower(p.name) LIMIT ${CAP}`)).map(partyJson);
  const invoices = await q(
    `SELECT i.invoice_date::text AS d, i.due_date::text AS due, i.invoice_no, i.doc_type, COALESCE(NULLIF(i.party_name,''),'Cash Customer') AS party,
            i.party_phone, i.taxable_value, i.cgst, i.sgst, i.igst, i.tax_total, i.grand_total, i.amount_paid, i.payment_method, i.status
       FROM invoices i WHERE i.business_id = $1 ORDER BY i.invoice_date, i.id LIMIT ${CAP}`);
  const lines = await q(
    `SELECT i.invoice_no, i.invoice_date::text AS d, l.name, l.hsn, l.unit, l.qty, l.rate, l.discount_amount, l.gst_slab, l.taxable_value, l.tax_amount, l.line_total
       FROM invoice_lines l JOIN invoices i ON i.id = l.invoice_id WHERE i.business_id = $1 ORDER BY i.invoice_date, i.id, l.id LIMIT ${CAP * 3}`);
  const purchases = await q(
    `SELECT p.bill_date::text AS d, p.bill_no, NULLIF(p.supplier_name,'') AS supplier, p.supplier_gstin, p.taxable_value, p.tax_total, p.grand_total, p.amount_paid, p.payment_status, p.status
       FROM purchases p WHERE p.business_id = $1 ORDER BY p.bill_date, p.id LIMIT ${CAP}`);
  const purchaseLines = await q(
    `SELECT p.bill_no, p.bill_date::text AS d, l.name, l.hsn, l.qty, l.rate, l.gst_slab, l.taxable_value, l.line_total
       FROM purchase_lines l JOIN purchases p ON p.id = l.purchase_id WHERE p.business_id = $1 ORDER BY p.bill_date, p.id, l.id LIMIT ${CAP * 3}`);
  const payments = await q(
    `SELECT py.payment_date::text AS d, py.direction, COALESCE(p.name,'Cash Customer') AS party, py.amount, py.mode, py.reference_no, py.notes
       FROM payments py LEFT JOIN parties p ON p.id = py.party_id WHERE py.business_id = $1 ORDER BY py.payment_date, py.id LIMIT ${CAP}`);
  const expenses = await q(
    `SELECT e.entry_date::text AS d, e.kind, e.category, e.amount, e.gst_amount, e.mode, e.note
       FROM expenses e WHERE e.business_id = $1 ORDER BY e.entry_date, e.id LIMIT ${CAP}`);

  const sheets = [
    { name: 'Items', rows: [
      ['Name*', 'SKU', 'Category', 'Unit', 'HSN', 'Barcode', 'Purchase price (Rs)', 'Selling price (Rs)', 'GST %', 'Opening stock', 'Low stock alert'],
      ...items.map((i) => [i.name, i.sku || '', i.category || '', i.unit || 'pcs', i.hsn || '', i.barcode || '', rs(i.purchase_price), rs(i.selling_price),
        Number(i.gst_rate || 0), Number(i.stock_qty || 0), Number(i.low_stock_level || 0)]),
    ] },
    { name: 'Parties', rows: [
      ['Name*', 'Type', 'Phone', 'Email', 'GSTIN', 'State', 'Billing address', 'Shipping address', 'Opening balance (Rs)', 'Balance type', 'Credit limit (Rs)', 'Payment terms'],
      ...parties.map((p) => [p.name, p.type, p.phone || '', p.email || '', p.gstin || '', p.state || '', p.billing_address || '', p.shipping_address || '',
        Math.abs(rs(p.balance)), Number(p.balance) < 0 ? 'to pay' : 'to receive', rs(p.credit_limit), p.payment_term || 'Immediate']),
    ] },
  ];
  {
    sheets.push({ name: 'Sales Invoices', rows: [
      ['Date', 'Due date', 'Invoice no', 'Type', 'Customer', 'Customer phone', 'Taxable (Rs)', 'CGST (Rs)', 'SGST (Rs)', 'IGST (Rs)', 'GST total (Rs)', 'Total (Rs)', 'Received (Rs)', 'Balance (Rs)', 'Payment method', 'Status'],
      ...invoices.map((r) => [r.d, d(r.due), r.invoice_no, r.doc_type || 'invoice', r.party, r.party_phone || '', rs(r.taxable_value), rs(r.cgst), rs(r.sgst), rs(r.igst), rs(r.tax_total),
        rs(r.grand_total), rs(r.amount_paid), rs(Number(r.grand_total) - Number(r.amount_paid)), r.payment_method || '', r.status]),
    ] });
  }
  {
    sheets.push({ name: 'Sales Invoice Items', rows: [
      ['Invoice no', 'Date', 'Item', 'HSN', 'Unit', 'Qty', 'Rate (Rs)', 'Discount (Rs)', 'GST %', 'Taxable (Rs)', 'GST (Rs)', 'Line total (Rs)'],
      ...lines.map((r) => [r.invoice_no, r.d, r.name, r.hsn || '', r.unit || '', Number(r.qty), rs(r.rate), rs(r.discount_amount), Number(r.gst_slab), rs(r.taxable_value), rs(r.tax_amount), rs(r.line_total)]),
    ] });
  }
  sheets.push(
    { name: 'Purchases', rows: [
      ['Date', 'Bill no', 'Supplier', 'Supplier GSTIN', 'Taxable (Rs)', 'GST (Rs)', 'Total (Rs)', 'Paid (Rs)', 'Payment status', 'Status'],
      ...purchases.map((r) => [r.d, r.bill_no, r.supplier || '', r.supplier_gstin || '', rs(r.taxable_value), rs(r.tax_total), rs(r.grand_total), rs(r.amount_paid), r.payment_status, r.status]),
    ] },
    { name: 'Purchase Items', rows: [
      ['Bill no', 'Date', 'Item', 'HSN', 'Qty (pcs)', 'Rate (Rs)', 'GST %', 'Taxable (Rs)', 'Line total (Rs)'],
      ...purchaseLines.map((r) => [r.bill_no, r.d, r.name, r.hsn || '', Number(r.qty), rs(r.rate), Number(r.gst_slab), rs(r.taxable_value), rs(r.line_total)]),
    ] },
    { name: 'Payments', rows: [
      ['Date', 'Direction', 'Party', 'Amount (Rs)', 'Mode', 'Reference', 'Notes'],
      ...payments.map((r) => [r.d, r.direction === 'in' ? 'received' : 'paid', r.party, rs(r.amount), r.mode, r.reference_no || '', r.notes || '']),
    ] },
    { name: 'Expenses', rows: [
      ['Date', 'Kind', 'Category', 'Amount (Rs)', 'GST included (Rs)', 'Mode', 'Note'],
      ...expenses.map((r) => [r.d, r.kind === 'income' ? 'other income' : 'expense', r.category, rs(r.amount), rs(r.gst_amount), r.mode, r.note || '']),
    ] },
    { name: 'About', rows: [
      ['Aviraxo data export'],
      [`Business: ${business.name || ''}`],
      [`Exported on ${new Date().toISOString().slice(0, 10)}`],
      ['All amounts are in rupees.'],
      ['Items and Parties sheets can be imported back into Aviraxo (Settings > Import / Export).'],
      ['Items: "Opening stock" is the stock on hand when exported. Parties: "Opening balance" is the amount owed when exported.'],
      ['Sales, purchases, payments and expenses sheets are for reading and for use in other apps; they are not re-imported.'],
    ] },
  );
  return { counts: { items: items.length, parties: parties.length }, file: writeXlsx(sheets) };
}

module.exports = { build };
