/**
 * Purchase bills: stock received from a supplier. Every function takes a database client (runs in the caller's transaction).
 * Stock is always kept in pieces (qty is in the item's base unit); money is integer paise, computed by the same maths as invoices.
 */
const { notFound, badRequest, conflict } = require('../utils/errors');
const { computeInvoice } = require('../utils/invoiceMath');
const { stateCodeFromName } = require('../utils/states');
const { todayIST } = require('../utils/time');
const { allowsNegativeStock } = require('./itemQueries');
const { audit } = require('../utils/audit');

const payStatus = (paid, total) => (total === 0 || paid >= total ? 'paid' : paid > 0 ? 'partial' : 'unpaid');
const rupees = (p) => `₹${(p / 100).toFixed(2)}`;

async function loadParty(c, biz, supplierId) {
  if (!supplierId) return null;
  const { rows } = await c.query('SELECT * FROM parties WHERE id = $1 AND business_id = $2 AND is_active', [supplierId, biz.id]);
  if (!rows[0]) throw notFound('Supplier not found');
  return rows[0];
}

async function lockItems(c, biz, ids) {
  const items = new Map();
  const list = [...new Set(ids.filter(Boolean))].sort((a, b) => a - b);
  if (list.length) {
    const { rows } = await c.query('SELECT * FROM items WHERE business_id = $1 AND id = ANY($2::bigint[]) ORDER BY id FOR UPDATE', [biz.id, list]);
    rows.forEach((r) => items.set(r.id, r));
  }
  return items;
}

async function insertLines(c, { biz, userId, purchaseId, lines, calc, items, gstEnabled, updatePrices }) {
  for (let i = 0; i < lines.length; i++) {
    const l = lines[i];
    const r = calc.lines[i];
    await c.query(
      `INSERT INTO purchase_lines (purchase_id, item_id, name, unit, hsn, gst_slab, qty, rate, discount_is_percent, discount_value,
          line_base, discount_amount, taxable_value, tax_amount, cgst, sgst, igst, line_total)
       VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18)`,
      [purchaseId, l.item_id || null, l.name, l.unit || 'pcs', l.hsn || '', gstEnabled ? l.gst_slab || 0 : 0, l.qty, l.rate,
       l.discount_is_percent !== false, l.discount_value || 0, r.line_base, r.discount_amount, r.taxable_value, r.tax_amount,
       r.cgst, r.sgst, r.igst, r.line_total]);
    const it = l.item_id ? items.get(l.item_id) : null;
    if (it && it.stock_enabled) {
      await c.query(
        `INSERT INTO stock_movements (business_id, item_id, qty_in, reason, ref_type, ref_id, created_by)
         VALUES ($1,$2,$3,'purchase','purchase',$4,$5)`, [biz.id, it.id, l.qty, purchaseId, userId]);
    }
    if (it && updatePrices && l.qty > 0) {
      // cost per piece = taxable value (net of discount, before GST) / pieces
      await c.query('UPDATE items SET purchase_price = $3, updated_at = now() WHERE id = $1 AND business_id = $2',
        [it.id, biz.id, Math.round(r.taxable_value / l.qty)]);
    }
  }
}

async function createPurchase(c, { biz, userId, body: b }) {
  const supplier = await loadParty(c, biz, b.supplier_id);
  const billDate = b.bill_date || todayIST();
  const gstEnabled = !!b.gst_enabled && !!biz.gst_registered;
  const supplyState = (supplier && stateCodeFromName(supplier.state)) || biz.state_code || null;
  const interstate = gstEnabled && !!supplyState && !!biz.state_code && supplyState !== biz.state_code;
  const items = await lockItems(c, biz, b.lines.map((l) => l.item_id));
  if (b.lines.some((l) => l.item_id && !items.has(l.item_id))) throw badRequest('One or more items were not found');
  const calc = computeInvoice(b.lines, { gstEnabled, interstate });
  const paid = b.amount_paid || 0;
  if (paid > calc.grand_total) throw badRequest('Amount paid cannot be more than the bill total');

  let id;
  try {
    const { rows } = await c.query(
      `INSERT INTO purchases (business_id, bill_no, bill_date, supplier_id, supplier_name, supplier_phone, supplier_gstin, gst_enabled, is_interstate,
          notes, subtotal, discount_total, taxable_value, cgst, sgst, igst, tax_total, grand_total, amount_paid, payment_status, created_by)
       VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,$20,$21) RETURNING id`,
      [biz.id, b.bill_no, billDate, supplier ? supplier.id : null, supplier ? supplier.name : (b.supplier_name || ''), supplier ? supplier.phone : '',
       supplier ? supplier.gstin || '' : '', gstEnabled, interstate, b.notes || '', calc.subtotal, calc.discount_total, calc.taxable_value,
       calc.cgst, calc.sgst, calc.igst, calc.tax_total, calc.grand_total, paid, payStatus(paid, calc.grand_total), userId]);
    id = rows[0].id;
  } catch (e) {
    if (e.code === '23505') throw conflict(`Bill ${b.bill_no} from this supplier is already recorded.`);
    throw e;
  }
  await insertLines(c, { biz, userId, purchaseId: id, lines: b.lines, calc, items, gstEnabled, updatePrices: b.update_prices !== false });
  await audit(c, { businessId: biz.id, userId, entity: 'purchase', entityId: id, action: 'create', details: { bill_no: b.bill_no, grand_total: calc.grand_total } });
  return id;
}

async function checkStockAfter(c, biz, items, ids, label) {
  if (allowsNegativeStock(biz)) return;
  const stockItems = ids.filter((i) => items.get(i) && items.get(i).stock_enabled);
  if (!stockItems.length) return;
  const { rows } = await c.query(
    'SELECT item_id, SUM(qty_in - qty_out) AS stock FROM stock_movements WHERE item_id = ANY($1::bigint[]) GROUP BY item_id', [stockItems]);
  for (const r of rows) {
    if (Number(r.stock) < 0) throw conflict(`${label} would make stock of "${items.get(r.item_id).name}" negative (some of it is already sold).`);
  }
}

async function updatePurchase(c, { biz, userId, id, body: b }) {
  const { rows: cur } = await c.query('SELECT * FROM purchases WHERE id=$1 AND business_id=$2 FOR UPDATE', [id, biz.id]);
  const p = cur[0];
  if (!p) throw notFound('Purchase not found');
  if (p.status === 'cancelled') throw conflict('This purchase is cancelled and locked.');
  const supplierId = b.supplier_id === undefined ? p.supplier_id : (b.supplier_id || null);
  const supplier = await loadParty(c, biz, supplierId);
  const billDate = b.bill_date || String(p.bill_date).slice(0, 10);
  const gstEnabled = !!b.gst_enabled && !!biz.gst_registered;
  const supplyState = (supplier && stateCodeFromName(supplier.state)) || biz.state_code || null;
  const interstate = gstEnabled && !!supplyState && !!biz.state_code && supplyState !== biz.state_code;
  const { rows: oldLines } = await c.query('SELECT * FROM purchase_lines WHERE purchase_id = $1 ORDER BY id', [id]);
  const items = await lockItems(c, biz, [...b.lines.map((l) => l.item_id), ...oldLines.map((l) => l.item_id)]);
  if (b.lines.some((l) => l.item_id && !items.has(l.item_id))) throw badRequest('One or more items were not found');
  const calc = computeInvoice(b.lines, { gstEnabled, interstate });
  const paid = b.amount_paid === undefined ? p.amount_paid : b.amount_paid;
  if (paid > calc.grand_total) throw badRequest('Amount paid cannot be more than the bill total');

  // take the old stock back out, then bring the new in
  for (const l of oldLines) {
    const it = l.item_id ? items.get(l.item_id) : null;
    if (it && it.stock_enabled) {
      await c.query(`INSERT INTO stock_movements (business_id, item_id, qty_out, reason, ref_type, ref_id, created_by) VALUES ($1,$2,$3,'purchase_edit','purchase',$4,$5)`,
        [biz.id, it.id, l.qty, id, userId]);
    }
  }
  try {
    await c.query(
      `UPDATE purchases SET bill_no=$2, bill_date=$3, supplier_id=$4, supplier_name=$5, supplier_phone=$6, supplier_gstin=$7, gst_enabled=$8, is_interstate=$9,
          notes=$10, subtotal=$11, discount_total=$12, taxable_value=$13, cgst=$14, sgst=$15, igst=$16, tax_total=$17, grand_total=$18,
          amount_paid=$19, payment_status=$20, updated_at=now() WHERE id=$1`,
      [id, b.bill_no || p.bill_no, billDate, supplier ? supplier.id : null, supplier ? supplier.name : (b.supplier_name || ''), supplier ? supplier.phone : '',
       supplier ? supplier.gstin || '' : '', gstEnabled, interstate, b.notes ?? p.notes, calc.subtotal, calc.discount_total, calc.taxable_value,
       calc.cgst, calc.sgst, calc.igst, calc.tax_total, calc.grand_total, paid, payStatus(paid, calc.grand_total)]);
  } catch (e) {
    if (e.code === '23505') throw conflict(`Bill ${b.bill_no} from this supplier is already recorded.`);
    throw e;
  }
  await c.query('DELETE FROM purchase_lines WHERE purchase_id = $1', [id]);
  await insertLines(c, { biz, userId, purchaseId: id, lines: b.lines, calc, items, gstEnabled, updatePrices: false });
  await checkStockAfter(c, biz, items, [...items.keys()], 'This change');
  const sum = (ls) => ls.map((l) => ({ name: l.name, qty: Number(l.qty), rate: Number(l.rate) }));
  await audit(c, { businessId: biz.id, userId, entity: 'purchase', entityId: id, action: 'edit',
    details: { bill_no: p.bill_no, before: { grand_total: p.grand_total, lines: sum(oldLines) }, after: { grand_total: calc.grand_total, lines: sum(b.lines) } } });
}

async function cancelPurchase(c, { biz, userId, id, reason }) {
  const { rows: cur } = await c.query('SELECT * FROM purchases WHERE id=$1 AND business_id=$2 FOR UPDATE', [id, biz.id]);
  const p = cur[0];
  if (!p) throw notFound('Purchase not found');
  if (p.status === 'cancelled') throw conflict('Purchase is already cancelled');
  const { rows: lines } = await c.query('SELECT * FROM purchase_lines WHERE purchase_id = $1', [id]);
  const items = await lockItems(c, biz, lines.map((l) => l.item_id));
  for (const l of lines) {
    const it = l.item_id ? items.get(l.item_id) : null;
    if (it && it.stock_enabled) {
      await c.query(`INSERT INTO stock_movements (business_id, item_id, qty_out, reason, ref_type, ref_id, created_by) VALUES ($1,$2,$3,'purchase_cancel','purchase',$4,$5)`,
        [biz.id, it.id, l.qty, id, userId]);
    }
  }
  await checkStockAfter(c, biz, items, [...items.keys()], 'Cancelling this purchase');
  await c.query(`UPDATE purchases SET status='cancelled', cancel_reason=$2, updated_at=now() WHERE id=$1`, [id, reason]);
  await audit(c, { businessId: biz.id, userId, entity: 'purchase', entityId: id, action: 'cancel', details: { bill_no: p.bill_no, reason } });
}

/** Record a payment made to the supplier against this bill. */
async function payPurchase(c, { biz, userId, id, amount }) {
  const { rows: cur } = await c.query('SELECT * FROM purchases WHERE id=$1 AND business_id=$2 FOR UPDATE', [id, biz.id]);
  const p = cur[0];
  if (!p) throw notFound('Purchase not found');
  if (p.status === 'cancelled') throw conflict('This purchase is cancelled.');
  if (!Number.isInteger(amount) || amount <= 0) throw badRequest('Enter an amount greater than zero');
  if (amount > p.grand_total - p.amount_paid) throw badRequest(`Only ${rupees(p.grand_total - p.amount_paid)} is still due on this bill`);
  const paid = p.amount_paid + amount;
  await c.query('UPDATE purchases SET amount_paid=$2, payment_status=$3, updated_at=now() WHERE id=$1', [id, paid, payStatus(paid, p.grand_total)]);
  await audit(c, { businessId: biz.id, userId, entity: 'purchase', entityId: id, action: 'payment', details: { amount } });
}

async function loadPurchase(db, businessId, id) {
  const { rows } = await db.query(`SELECT p.*, p.grand_total - p.amount_paid AS balance_due FROM purchases p WHERE p.id = $1 AND p.business_id = $2`, [id, businessId]);
  if (!rows[0]) throw notFound('Purchase not found');
  const { rows: lines } = await db.query('SELECT * FROM purchase_lines WHERE purchase_id = $1 ORDER BY id', [id]);
  const { rows: history } = await db.query(
    `SELECT a.action, a.details, a.created_at, u.name AS by_name FROM audit_logs a LEFT JOIN users u ON u.id = a.user_id
      WHERE a.business_id = $1 AND a.entity = 'purchase' AND a.entity_id = $2 ORDER BY a.id DESC LIMIT 30`, [businessId, id]);
  return { ...rows[0], lines, history };
}

async function listPurchases(db, businessId, { supplier_id, from, to, status = 'active', limit = 200, offset = 0 }) {
  const params = [businessId];
  const where = ['p.business_id = $1'];
  if (status !== 'all') { params.push(status); where.push(`p.status = $${params.length}`); }
  if (supplier_id) { params.push(supplier_id); where.push(`p.supplier_id = $${params.length}`); }
  if (from) { params.push(from); where.push(`p.bill_date >= $${params.length}`); }
  if (to) { params.push(to); where.push(`p.bill_date <= $${params.length}`); }
  params.push(limit, offset);
  const { rows } = await db.query(
    `SELECT p.*, p.grand_total - p.amount_paid AS balance_due, (SELECT COUNT(*) FROM purchase_lines l WHERE l.purchase_id = p.id) AS line_count
       FROM purchases p WHERE ${where.join(' AND ')} ORDER BY p.bill_date DESC, p.id DESC LIMIT $${params.length - 1} OFFSET $${params.length}`, params);
  const { rows: [t] } = await db.query(
    `SELECT COALESCE(SUM(grand_total),0) AS total, COALESCE(SUM(grand_total - amount_paid),0) AS payable FROM purchases p WHERE ${where.slice(0, where.length).join(' AND ')}`,
    params.slice(0, params.length - 2));
  return { purchases: rows, totals: { total: Number(t.total), payable: Number(t.payable) } };
}

module.exports = { createPurchase, updatePurchase, cancelPurchase, payPurchase, loadPurchase, listPurchases };
