/**
 * Invoice business logic. Every function takes a database client so it can run inside the caller's transaction.
 * (Kept apart from the Express route so it can be tested directly against PostgreSQL.)
 */
const { notFound, badRequest, conflict } = require('../utils/errors');
const { computeInvoice } = require('../utils/invoiceMath');
const { stateCodeFromName } = require('../utils/states');
const { normalizeMode, isCreditMethod, termDays } = require('../utils/payments');
const { todayIST } = require('../utils/time');
const { recordPayment } = require('./payments');
const { BALANCE_SQL } = require('./partyQueries');
const { allowsNegativeStock } = require('./itemQueries');
const { audit } = require('../utils/audit');
const { ensureMainGodown, getGodown, assertGodownStock } = require('./godowns');

const DOC_TYPES = ['gstInvoice', 'retailInvoice', 'estimate', 'proforma', 'deliveryChallan'];
const BOOK_TYPES = ['gstInvoice', 'retailInvoice'];            // these move stock and create receivables
const SERIES = { gstInvoice: 'INV', retailInvoice: 'INV', estimate: 'EST', proforma: 'PRO', deliveryChallan: 'DC' };

const addDays = (iso, n) => {
  const d = new Date(`${iso}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
};
const rupees = (paise) => `₹${(paise / 100).toFixed(2)}`;

/** Business switches from Settings > Taxes & GST. Server-side so a stale or hacked app cannot bypass them. */
function taxOptions(biz, b) {
  const st = biz.settings || {};
  const composite = st.compositeScheme === true;               // composite dealers cannot charge GST (Bill of Supply)
  const tcsRate = Number(b.tcs_rate || 0), tdsRate = Number(b.tds_rate || 0);
  if (tcsRate > 0 && st.enableTcs !== true) throw badRequest('TCS is switched off. Enable it in Settings > Taxes & GST.');
  if (tdsRate > 0 && st.enableTds !== true) throw badRequest('TDS is switched off. Enable it in Settings > Taxes & GST.');
  if (b.e_way_bill_no && st.eWayBill === false) throw badRequest('E-Way Bill No. is switched off in Settings > Taxes & GST.');
  if (b.reverse_charge && st.reverseCharge === false) throw badRequest('Reverse charge is switched off in Settings > Taxes & GST.');
  return { composite, tcsRate, tdsRate };
}

/** Due date: explicit date wins, else "Net 30" style invoice terms, else the customer's own payment term. */
function dueFrom({ explicit, terms, partyTerm, invoiceDate }) {
  if (explicit) return explicit;
  const days = termDays(terms || partyTerm);
  return days > 0 ? addDays(invoiceDate, days) : null;
}

/** Writes the Vyapar-style header fields (kept out of the big INSERT so the original columns stay untouched). */
async function saveHeaderExtras(c, id, { godownId, paymentTerms, eWay, reverseCharge, calc, tcsRate, tdsRate }) {
  await c.query(
    `UPDATE invoices SET godown_id=$2, payment_terms=$3, e_way_bill_no=$4, reverse_charge=$5, cess_total=$6,
            tcs_rate=$7, tcs_amount=$8, tds_rate=$9, tds_amount=$10 WHERE id=$1`,
    [id, godownId || null, paymentTerms || '', eWay || '', !!reverseCharge, calc.cess_total, tcsRate, calc.tcs_amount, tdsRate, calc.tds_amount]);
}

async function insertLine(c, invoiceId, l, r, gstEnabled) {
  await c.query(
    `INSERT INTO invoice_lines (invoice_id, item_id, name, unit, hsn, gst_slab, qty, rate, discount_is_percent, discount_value,
        line_base, discount_amount, taxable_value, tax_amount, cgst, sgst, igst, line_total,
        tax_inclusive, mrp, batch_no, mfg_date, exp_date, model_no, size, cess_rate, additional_cess, cess_amount)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,$20,$21,$22,$23,$24,$25,$26,$27,$28)`,
    [invoiceId, l.item_id || null, l.name, l.unit || 'pcs', l.hsn || '', gstEnabled ? l.gst_slab || 0 : 0, l.qty, l.rate,
     l.discount_is_percent !== false, l.discount_value || 0, r.line_base, r.discount_amount, r.taxable_value, r.tax_amount,
     r.cgst, r.sgst, r.igst, r.line_total,
     !!l.tax_inclusive, l.mrp || 0, l.batch_no || '', l.mfg_date || null, l.exp_date || null, l.model_no || '', l.size || '',
     gstEnabled ? l.cess_rate || 0 : 0, gstEnabled ? l.additional_cess || 0 : 0, r.cess_amount]);
}

function assertLineDates(lines) {
  for (const l of lines) {
    if (l.mfg_date && l.exp_date && l.exp_date < l.mfg_date) throw badRequest(`"${l.name}": expiry date is before the manufacturing date`);
  }
}

/** consume=true takes the next number (row-locked until commit); false only previews it. */
async function nextNumber(client, businessId, docType, { consume }) {
  const series = SERIES[docType];
  if (consume) {
    const { rows } = await client.query(
      `INSERT INTO document_sequences (business_id, series, last_number) VALUES ($1,$2,1)
       ON CONFLICT (business_id, series) DO UPDATE SET last_number = document_sequences.last_number + 1
       RETURNING last_number`, [businessId, series]);
    return `${series}-${String(rows[0].last_number).padStart(5, '0')}`;
  }
  const { rows } = await client.query('SELECT last_number FROM document_sequences WHERE business_id=$1 AND series=$2', [businessId, series]);
  return `${series}-${String((rows[0]?.last_number || 0) + 1).padStart(5, '0')}`;
}

async function createInvoice(c, { biz, userId, body: b }) {
  // Offline billing: the phone may push the same document twice. A repeated client_ref returns the invoice already saved.
  if (b.client_ref) {
    const { rows: dup } = await c.query('SELECT id FROM invoices WHERE business_id = $1 AND client_ref = $2', [biz.id, b.client_ref]);
    if (dup[0]) return dup[0].id;
  }
  const affectsBooks = BOOK_TYPES.includes(b.doc_type);
  const invoiceDate = b.invoice_date || todayIST();
  const opt = taxOptions(biz, b);
  assertLineDates(b.lines);

  // Godown the goods leave from (only when the business uses godowns; otherwise stock stays in the Main Godown)
  let godown = null;
  if (b.godown_id) godown = await getGodown(c, biz.id, b.godown_id);
  else if (biz.settings?.godownManagement === true) godown = await ensureMainGodown(c, biz.id);

  // 1. Party (tenant-checked, locked so the credit-limit check cannot race another invoice)
  let party = null;
  if (b.party_id) {
    const { rows } = await c.query(
      `SELECT p.*, (${BALANCE_SQL}) AS balance FROM parties p WHERE p.id = $1 AND p.business_id = $2 AND p.is_active FOR UPDATE OF p`,
      [b.party_id, biz.id]);
    party = rows[0];
    if (!party) throw notFound('Party not found');
  }

  // 2. GST: only for GST-registered businesses; tax type from place of supply
  const gstEnabled = !!b.gst_enabled && !!biz.gst_registered && !opt.composite;
  const placeOfSupply = (party && stateCodeFromName(party.state)) || biz.state_code || null;
  const interstate = gstEnabled && !!placeOfSupply && !!biz.state_code && placeOfSupply !== biz.state_code;

  // 3. Items (tenant-checked, locked in id order to avoid deadlocks)
  const itemIds = [...new Set(b.lines.filter((l) => l.item_id).map((l) => l.item_id))].sort((x, y) => x - y);
  const items = new Map();
  if (itemIds.length) {
    const { rows } = await c.query('SELECT * FROM items WHERE business_id = $1 AND id = ANY($2::bigint[]) ORDER BY id FOR UPDATE', [biz.id, itemIds]);
    rows.forEach((r) => items.set(r.id, r));
    if (rows.length !== itemIds.length) throw badRequest('One or more items were not found');
  }

  // 4. Money maths (pure, server-side)
  const calc = computeInvoice(b.lines, { gstEnabled, interstate, tcsRate: opt.tcsRate, tdsRate: opt.tdsRate });

  // 5. Stock check, aggregated per item so the same item on two lines is checked together
  if (affectsBooks && !allowsNegativeStock(biz) && godown) {
    const need = new Map(), names = new Map();
    b.lines.forEach((l) => {
      const it = l.item_id ? items.get(l.item_id) : null;
      if (it && it.stock_enabled) { need.set(it.id, (need.get(it.id) || 0) + l.qty); names.set(it.id, it.name); }
    });
    if (need.size) await assertGodownStock(c, godown, need, names);
  } else if (affectsBooks && !allowsNegativeStock(biz)) {
    const need = new Map();
    b.lines.forEach((l) => {
      const it = l.item_id ? items.get(l.item_id) : null;
      if (it && it.stock_enabled) need.set(it.id, (need.get(it.id) || 0) + l.qty);
    });
    if (need.size) {
      const { rows } = await c.query(
        `SELECT item_id, SUM(qty_in - qty_out) AS stock FROM stock_movements WHERE item_id = ANY($1::bigint[]) GROUP BY item_id`,
        [[...need.keys()]]);
      const stock = new Map(rows.map((r) => [r.item_id, r.stock]));
      for (const [itemId, qty] of need) {
        const have = stock.get(itemId) || 0;
        if (have < qty) throw conflict(`Not enough stock for "${items.get(itemId).name}": ${have} in stock, ${qty} needed`);
      }
    }
  }

  // 6. Payment at the counter, and the credit limit on what stays unpaid
  let paid = 0;
  if (affectsBooks) {
    paid = b.paid_amount !== undefined ? b.paid_amount : isCreditMethod(b.payment_method) ? 0 : calc.grand_total;
    if (paid > calc.grand_total) throw badRequest('Payment cannot be more than the invoice total');
    if (!party && paid < calc.grand_total) throw badRequest('Cash / walk-in sales must be paid in full. Select a customer to sell on credit.');
    if (party && party.credit_limit > 0) {
      const after = party.balance + calc.grand_total - paid;
      if (after > party.credit_limit) {
        throw conflict(`Credit limit exceeded for ${party.name}: limit ${rupees(party.credit_limit)}, balance would be ${rupees(after)}`);
      }
    }
  }

  // 7. Number, due date
  const invoiceNo = await nextNumber(c, biz.id, b.doc_type, { consume: true });
  let dueDate = b.due_date || null;
  if (!dueDate && affectsBooks && paid < calc.grand_total && (b.payment_terms || party)) {
    dueDate = dueFrom({ explicit: null, terms: b.payment_terms, partyTerm: party && party.payment_term, invoiceDate });
  }

  // 8. Save invoice + lines
  const status = !affectsBooks ? 'open' : calc.grand_total === 0 ? 'paid' : 'unpaid';
  const { rows: inv } = await c.query(
    `INSERT INTO invoices (business_id, doc_type, affects_books, invoice_no, invoice_date, due_date, party_id, cash_customer,
        party_name, party_phone, party_gst_registered, business_name, business_address, business_gstin, business_state, currency,
        gst_enabled, place_of_supply, is_interstate, payment_method, notes, terms, subtotal, discount_total, taxable_value,
        cgst, sgst, igst, tax_total, grand_total, amount_paid, status, created_by, client_ref)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,$20,$21,$22,$23,$24,$25,$26,$27,$28,$29,$30,0,$31,$32,$33)
     RETURNING id`,
    [biz.id, b.doc_type, affectsBooks, invoiceNo, invoiceDate, dueDate, party ? party.id : null, !!b.cash_customer,
     party ? party.name : b.cash_customer ? 'Cash Customer' : '', party ? party.phone : '', party ? party.gst_registered : false,
     biz.name, biz.address || '', biz.gstin || '', biz.state || '', biz.currency || 'INR',
     gstEnabled, placeOfSupply, interstate, b.payment_method, b.notes || '', b.terms || '', calc.subtotal, calc.discount_total,
     calc.taxable_value, calc.cgst, calc.sgst, calc.igst, calc.tax_total, calc.grand_total, status, userId, b.client_ref || null]);
  const invoiceId = inv[0].id;

  await saveHeaderExtras(c, invoiceId, { godownId: godown ? godown.id : null, paymentTerms: b.payment_terms, eWay: b.e_way_bill_no,
    reverseCharge: b.reverse_charge, calc, tcsRate: opt.tcsRate, tdsRate: opt.tdsRate });

  for (let i = 0; i < b.lines.length; i++) {
    const l = b.lines[i];
    const r = calc.lines[i];
    await insertLine(c, invoiceId, l, r, gstEnabled);
    const it = l.item_id ? items.get(l.item_id) : null;
    if (affectsBooks && it && it.stock_enabled) {
      await c.query(
        `INSERT INTO stock_movements (business_id, item_id, qty_out, reason, ref_type, ref_id, created_by, godown_id)
         VALUES ($1,$2,$3,'sale','invoice',$4,$5,$6)`, [biz.id, it.id, l.qty, invoiceId, userId, godown && !godown.is_default ? godown.id : null]);
    }
  }

  // 9. Payment received now
  if (paid > 0) {
    await recordPayment(c, {
      businessId: biz.id, userId, partyId: party ? party.id : null, amount: paid,
      mode: normalizeMode(b.payment_method), paymentDate: invoiceDate, referenceNo: '', notes: `Paid with ${invoiceNo}`,
      allocations: [{ invoice_id: invoiceId, amount: paid }],   // settles THIS invoice, not older ones
    });
  }
  await audit(c, { businessId: biz.id, userId, entity: 'invoice', entityId: invoiceId, action: 'create',
    details: { invoice_no: invoiceNo, grand_total: calc.grand_total } });
  return invoiceId;
}

async function loadInvoice(client, businessId, id) {
  const { rows } = await client.query(
    `SELECT i.*, i.grand_total - i.amount_paid AS balance_due, g.name AS godown_name
       FROM invoices i LEFT JOIN godowns g ON g.id = i.godown_id WHERE i.id = $1 AND i.business_id = $2`, [id, businessId]);
  if (!rows[0]) throw notFound('Invoice not found');
  const { rows: lines } = await client.query('SELECT * FROM invoice_lines WHERE invoice_id = $1 ORDER BY id', [id]);
  const { rows: payments } = await client.query(
    `SELECT p.id, p.payment_date, p.mode, p.reference_no, pa.amount FROM payment_allocations pa
       JOIN payments p ON p.id = pa.payment_id WHERE pa.invoice_id = $1 ORDER BY p.created_at, p.id`, [id]);
  return { ...rows[0], lines, payments };
}

/**
 * Cancel an invoice: stock goes back, and it stops counting as a sale or receivable.
 * Money already received: walk-in cash is treated as handed back (payment removed); a customer's payment stays on
 * their account as an advance. Proper refunds and credit notes arrive with the Returns module in Phase 2.
 */
async function cancelInvoice(c, { biz, userId, id, reason }) {
  const { rows } = await c.query('SELECT * FROM invoices WHERE id=$1 AND business_id=$2 FOR UPDATE', [id, biz.id]);
  const inv = rows[0];
  if (!inv) throw notFound('Invoice not found');
  if (inv.status === 'cancelled') throw conflict('Invoice is already cancelled');

  let refunded = 0;
  if (inv.affects_books) {
    await c.query(
      `INSERT INTO stock_movements (business_id, item_id, qty_in, reason, ref_type, ref_id, created_by, godown_id)
       SELECT $1, l.item_id, l.qty, 'sale_cancel', 'invoice', $2, $3, (SELECT CASE WHEN g.is_default THEN NULL ELSE g.id END FROM godowns g WHERE g.id = $4)
         FROM invoice_lines l JOIN items it ON it.id = l.item_id
        WHERE l.invoice_id = $2 AND it.stock_enabled`, [biz.id, id, userId, inv.godown_id]);

    const { rows: allocs } = await c.query(
      `SELECT pa.id, pa.amount, pa.payment_id, p.party_id FROM payment_allocations pa
         JOIN payments p ON p.id = pa.payment_id WHERE pa.invoice_id = $1`, [id]);
    for (const a of allocs) {
      await c.query('DELETE FROM payment_allocations WHERE id = $1', [a.id]);
      if (a.party_id === null) {
        refunded += a.amount;
        await c.query('DELETE FROM payments WHERE id = $1', [a.payment_id]);   // walk-in cash handed back
      }
    }
  }
  await c.query(
    `UPDATE invoices SET status='cancelled', amount_paid=0, cancelled_at=now(), cancel_reason=$2, updated_at=now() WHERE id=$1`,
    [id, reason]);
  await audit(c, { businessId: biz.id, userId, entity: 'invoice', entityId: id, action: 'cancel',
    details: { reason, invoice_no: inv.invoice_no, was_paid: inv.amount_paid, cash_refunded: refunded } });
}

/**
 * Edit a saved invoice in place (same number, same id). Stock is put back for the old lines and taken again for the new
 * ones, totals are recomputed by the server, and the audit log keeps the before/after totals and item lists.
 * Rules: cancelled invoices are locked; the new total can never be below what was already received; payments stay where
 * they are, so the customer cannot be changed once money was recorded against another customer.
 */
async function editInvoice(c, { biz, userId, id, body: b }) {
  const { rows: cur } = await c.query('SELECT * FROM invoices WHERE id=$1 AND business_id=$2 FOR UPDATE', [id, biz.id]);
  const inv = cur[0];
  if (!inv) throw notFound('Invoice not found');
  if (inv.status === 'cancelled') throw conflict('This invoice is cancelled and locked. Create a new invoice instead.');
  const affectsBooks = inv.affects_books;
  const invoiceDate = b.invoice_date || String(inv.invoice_date).slice(0, 10);
  const opt = taxOptions(biz, b);
  assertLineDates(b.lines);
  let godown = null;                                          // where the NEW stock comes from (old stock returns to inv.godown_id)
  if (b.godown_id) godown = await getGodown(c, biz.id, b.godown_id);
  else if (inv.godown_id) godown = await getGodown(c, biz.id, inv.godown_id).catch(() => null);
  const oldGodownCol = inv.godown_id ? (await c.query('SELECT is_default, id FROM godowns WHERE id=$1', [inv.godown_id])).rows[0] : null;
  const oldGodownId = oldGodownCol && !oldGodownCol.is_default ? oldGodownCol.id : null;

  // Party
  const newPartyId = b.party_id === undefined ? inv.party_id : (b.party_id || null);
  if (String(newPartyId || '') !== String(inv.party_id || '') && inv.amount_paid > 0) {
    throw conflict('Payments are already recorded for this customer. Cancel the invoice and create a new one to change the customer.');
  }
  let party = null;
  if (newPartyId) {
    const { rows } = await c.query(
      `SELECT p.*, (${BALANCE_SQL}) AS balance FROM parties p WHERE p.id = $1 AND p.business_id = $2 AND p.is_active FOR UPDATE OF p`, [newPartyId, biz.id]);
    party = rows[0];
    if (!party) throw notFound('Party not found');
  }

  const gstEnabled = !!b.gst_enabled && !!biz.gst_registered && !opt.composite;
  const placeOfSupply = (party && stateCodeFromName(party.state)) || biz.state_code || null;
  const interstate = gstEnabled && !!placeOfSupply && !!biz.state_code && placeOfSupply !== biz.state_code;

  const { rows: oldLines } = await c.query('SELECT * FROM invoice_lines WHERE invoice_id = $1 ORDER BY id', [id]);
  const itemIds = [...new Set([...b.lines.map((l) => l.item_id), ...oldLines.map((l) => l.item_id)].filter(Boolean))].sort((x, y) => x - y);
  const items = new Map();
  if (itemIds.length) {
    const { rows } = await c.query('SELECT * FROM items WHERE business_id = $1 AND id = ANY($2::bigint[]) ORDER BY id FOR UPDATE', [biz.id, itemIds]);
    rows.forEach((r) => items.set(r.id, r));
  }
  if (b.lines.some((l) => l.item_id && !items.has(l.item_id))) throw badRequest('One or more items were not found');

  const calc = computeInvoice(b.lines, { gstEnabled, interstate, tcsRate: opt.tcsRate, tdsRate: opt.tdsRate });
  // (a walk-in cash sale is exempt: its single cash payment is moved to the new total below)
  if (affectsBooks && party && calc.grand_total < inv.amount_paid) {
    throw conflict(`The new total (${rupees(calc.grand_total)}) is lower than the ${rupees(inv.amount_paid)} already received. Cancel or adjust the payment first.`);
  }

  // Put the old stock back, then check and take the new stock.
  if (affectsBooks) {
    for (const l of oldLines) {
      const it = l.item_id ? items.get(l.item_id) : null;
      if (it && it.stock_enabled) {
        await c.query(
          `INSERT INTO stock_movements (business_id, item_id, qty_in, reason, ref_type, ref_id, created_by, godown_id)
           VALUES ($1,$2,$3,'sale_edit','invoice',$4,$5,$6)`, [biz.id, it.id, l.qty, id, userId, oldGodownId]);
      }
    }
    if (!allowsNegativeStock(biz) && godown) {
      const need = new Map(), names = new Map();
      b.lines.forEach((l) => {
        const it = l.item_id ? items.get(l.item_id) : null;
        if (it && it.stock_enabled) { need.set(it.id, (need.get(it.id) || 0) + l.qty); names.set(it.id, it.name); }
      });
      if (need.size) await assertGodownStock(c, godown, need, names);
    } else if (!allowsNegativeStock(biz)) {
      const need = new Map();
      b.lines.forEach((l) => {
        const it = l.item_id ? items.get(l.item_id) : null;
        if (it && it.stock_enabled) need.set(it.id, (need.get(it.id) || 0) + l.qty);
      });
      if (need.size) {
        const { rows } = await c.query(
          `SELECT item_id, SUM(qty_in - qty_out) AS stock FROM stock_movements WHERE item_id = ANY($1::bigint[]) GROUP BY item_id`, [[...need.keys()]]);
        const stock = new Map(rows.map((r) => [r.item_id, Number(r.stock)]));
        for (const [itemId, qty] of need) {
          const have = stock.get(itemId) || 0;
          if (have < qty) throw conflict(`Not enough stock for "${items.get(itemId).name}": ${have} in stock, ${qty} needed`);
        }
      }
    }
  }

  // Credit limit: only matters when the invoice grows.
  if (affectsBooks && party && party.credit_limit > 0 && calc.grand_total > inv.grand_total) {
    const oldDue = String(inv.party_id) === String(party.id) ? inv.grand_total : 0;
    const after = party.balance - oldDue + calc.grand_total - inv.amount_paid;
    if (after > party.credit_limit) throw conflict(`Credit limit exceeded for ${party.name}: limit ${rupees(party.credit_limit)}, balance would be ${rupees(after)}`);
  }

  // Walk-in cash sale must stay paid in full: move the one cash payment to the new total.
  let amountPaid = inv.amount_paid;
  if (affectsBooks && !party && calc.grand_total !== inv.amount_paid) {
    const { rows: allocs } = await c.query('SELECT id, payment_id FROM payment_allocations WHERE invoice_id = $1', [id]);
    if (allocs.length !== 1) throw conflict('This cash sale has several payments, so its total cannot be changed. Cancel it and create a new one.');
    await c.query('UPDATE payment_allocations SET amount = $2 WHERE id = $1', [allocs[0].id, calc.grand_total]);
    await c.query('UPDATE payments SET amount = $2 WHERE id = $1', [allocs[0].payment_id, calc.grand_total]);
    amountPaid = calc.grand_total;
  }
  if (affectsBooks && !party && amountPaid < calc.grand_total) throw badRequest('Cash / walk-in sales must be paid in full. Select a customer to sell on credit.');

  const status = !affectsBooks ? 'open' : calc.grand_total === 0 || amountPaid >= calc.grand_total ? 'paid' : amountPaid > 0 ? 'partial' : 'unpaid';
  let dueDate = b.due_date === undefined ? (inv.due_date ? String(inv.due_date).slice(0, 10) : null) : b.due_date;
  if (!dueDate && affectsBooks && amountPaid < calc.grand_total && (b.payment_terms || inv.payment_terms || party)) {
    dueDate = dueFrom({ explicit: null, terms: b.payment_terms ?? inv.payment_terms, partyTerm: party && party.payment_term, invoiceDate });
  }

  await c.query(
    `UPDATE invoices SET invoice_date=$2, due_date=$3, party_id=$4, cash_customer=$5, party_name=$6, party_phone=$7, party_gst_registered=$8,
        gst_enabled=$9, place_of_supply=$10, is_interstate=$11, payment_method=$12, notes=$13, terms=$14, subtotal=$15, discount_total=$16,
        taxable_value=$17, cgst=$18, sgst=$19, igst=$20, tax_total=$21, grand_total=$22, amount_paid=$23, status=$24, updated_at=now()
      WHERE id=$1`,
    [id, invoiceDate, dueDate, party ? party.id : null, !party && b.cash_customer !== false,
     party ? party.name : 'Cash Customer', party ? party.phone : '', party ? party.gst_registered : false,
     gstEnabled, placeOfSupply, interstate, b.payment_method || inv.payment_method, b.notes ?? inv.notes, b.terms ?? inv.terms,
     calc.subtotal, calc.discount_total, calc.taxable_value, calc.cgst, calc.sgst, calc.igst, calc.tax_total, calc.grand_total, amountPaid, status]);

  await saveHeaderExtras(c, id, { godownId: godown ? godown.id : null,
    paymentTerms: b.payment_terms ?? inv.payment_terms, eWay: b.e_way_bill_no ?? inv.e_way_bill_no,
    reverseCharge: b.reverse_charge ?? inv.reverse_charge, calc, tcsRate: opt.tcsRate, tdsRate: opt.tdsRate });
  await c.query('DELETE FROM invoice_lines WHERE invoice_id = $1', [id]);
  for (let i = 0; i < b.lines.length; i++) {
    const l = b.lines[i];
    const r = calc.lines[i];
    await insertLine(c, id, l, r, gstEnabled);
    const it = l.item_id ? items.get(l.item_id) : null;
    if (affectsBooks && it && it.stock_enabled) {
      await c.query(
        `INSERT INTO stock_movements (business_id, item_id, qty_out, reason, ref_type, ref_id, created_by, godown_id)
         VALUES ($1,$2,$3,'sale','invoice',$4,$5,$6)`, [biz.id, it.id, l.qty, id, userId, godown && !godown.is_default ? godown.id : null]);
    }
  }
  const summarise = (ls) => ls.map((l) => ({ name: l.name, qty: Number(l.qty), rate: Number(l.rate) }));
  await audit(c, { businessId: biz.id, userId, entity: 'invoice', entityId: id, action: 'edit',
    details: { invoice_no: inv.invoice_no, before: { grand_total: inv.grand_total, lines: summarise(oldLines) },
      after: { grand_total: calc.grand_total, lines: summarise(b.lines) } } });
}

module.exports = { DOC_TYPES, BOOK_TYPES, nextNumber, createInvoice, editInvoice, loadInvoice, cancelInvoice };
