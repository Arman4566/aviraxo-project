// Invoice edit, purchase bills, Excel/CSV import and the new exports, against a real PostgreSQL database.
//   TEST_DB=aviraxo_it npm test   (db/schema.sql, phase2.sql and phase3.sql applied; tables are wiped first)
const test = require('node:test');
const assert = require('node:assert/strict');
const { PsqlSession, withTransaction } = require('./helpers/psqlClient');
const { createInvoice, editInvoice, cancelInvoice, loadInvoice } = require('../src/services/invoices');
const purchases = require('../src/services/purchases');
const importer = require('../src/services/importer');
const exporter = require('../src/services/exporter');
const fin = require('../src/services/finance');
const { writeXlsx, readXlsx } = require('../src/utils/xlsx');
const { ITEM_SELECT } = require('../src/services/itemQueries');

const DB = process.env.TEST_DB;
const skip = DB ? false : 'set TEST_DB to run';
const line = (o) => ({ unit: 'pcs', hsn: '', gst_slab: 18, discount_is_percent: true, discount_value: 0, tax_inclusive: false, ...o });
const body = (o) => ({ cash_customer: false, payment_method: 'Cash', gst_enabled: true, notes: '', terms: '', ...o });
const b64 = (buf) => Buffer.from(buf).toString('base64');

test('edit, purchases, import', { skip }, async (t) => {
  const s = new PsqlSession(DB);
  t.after(() => s.close());
  const q = (text, p) => s.query(text, p);
  const tx = (fn) => withTransaction(s, fn);
  await s.run('TRUNCATE users, businesses, parties, items, invoices, payments, audit_logs, purchases RESTART IDENTITY CASCADE');
  const { rows: [u] } = await q(`INSERT INTO users (firebase_uid, email) VALUES ('e1','a@b.c') RETURNING id`);
  const { rows: [b] } = await q(`INSERT INTO businesses (owner_user_id, name, gst_registered, gstin, state, state_code, settings) VALUES ($1,'Shop',true,'27AAPFU0939F1ZV','Maharashtra','27','{}') RETURNING *`, [u.id]);
  const mkItem = async (name, stock) => {
    const { rows: [i] } = await q(`INSERT INTO items (business_id, name, selling_price, gst_rate, gst_enabled, stock_enabled) VALUES ($1,$2,50000,18,true,true) RETURNING id`, [b.id, name]);
    if (stock) await q(`INSERT INTO stock_movements (business_id, item_id, qty_in, reason) VALUES ($1,$2,$3,'opening')`, [b.id, i.id, stock]);
    return i.id;
  };
  const mkParty = async (name, o = {}) => (await q(`INSERT INTO parties (business_id, name, state, type, credit_limit, phone, gstin) VALUES ($1,$2,$3,$4,$5,'9999999999',$6) RETURNING id`,
    [b.id, name, o.state || 'Maharashtra', o.type || 'customer', o.limit || 0, o.gstin || ''])).rows[0].id;
  const stockOf = async (id) => Number((await q(`${ITEM_SELECT} WHERE i.business_id = $1 AND i.id = $2`, [b.id, id])).rows[0].stock_qty);
  const mk = (o) => tx((c) => createInvoice(c, { biz: b, userId: u.id, body: body(o) }).then((id) => loadInvoice(c, b.id, id)));
  const edit = (id, o) => tx((c) => editInvoice(c, { biz: b, userId: u.id, id, body: body(o) }).then(() => loadInvoice(c, b.id, id)));

  const pen = await mkItem('Pen', 10);
  const cust = await mkParty('Sharma');

  await t.test('editing a cash sale: new total, stock follows, the one cash payment moves with it, audit keeps before/after', async () => {
    const inv = await mk({ doc_type: 'gstInvoice', cash_customer: true, lines: [line({ item_id: pen, name: 'Pen', qty: 2, rate: 10000 })] });
    assert.equal(inv.grand_total, 23600); assert.equal(await stockOf(pen), 8);
    const e = await edit(inv.id, { cash_customer: true, lines: [line({ item_id: pen, name: 'Pen', qty: 5, rate: 10000 })] });
    assert.equal(e.grand_total, 59000); assert.equal(e.amount_paid, 59000); assert.equal(e.status, 'paid'); assert.equal(e.invoice_no, inv.invoice_no);
    assert.equal(await stockOf(pen), 5);
    assert.equal(e.payments.reduce((a, p) => a + p.amount, 0), 59000);
    const { rows: [a] } = await q(`SELECT details FROM audit_logs WHERE entity='invoice' AND entity_id=$1 AND action='edit'`, [inv.id]);
    assert.equal(a.details.before.grand_total, 23600); assert.equal(a.details.after.grand_total, 59000);
    const down = await edit(inv.id, { cash_customer: true, lines: [line({ item_id: pen, name: 'Pen', qty: 1, rate: 10000 })] });
    assert.equal(down.grand_total, 11800); assert.equal(await stockOf(pen), 9);
  });

  await t.test('editing a credit invoice keeps payments; total below what was received is refused; customer cannot change after payment', async () => {
    const inv = await mk({ doc_type: 'gstInvoice', party_id: cust, payment_method: 'UPI', paid_amount: 10000, lines: [line({ item_id: pen, name: 'Pen', qty: 1, rate: 50000 })] });
    assert.equal(inv.status, 'partial');
    const e = await edit(inv.id, { party_id: cust, lines: [line({ item_id: pen, name: 'Pen', qty: 2, rate: 50000 })] });
    assert.equal(e.grand_total, 118000); assert.equal(e.amount_paid, 10000); assert.equal(e.status, 'partial');
    await assert.rejects(edit(inv.id, { party_id: cust, lines: [line({ name: 'Tiny', qty: 1, rate: 100, gst_slab: 0 })] }), /lower than/);
    const other = await mkParty('Other');
    await assert.rejects(edit(inv.id, { party_id: other, lines: [line({ item_id: pen, name: 'Pen', qty: 1, rate: 50000 })] }), /Payments are already recorded/);
  });

  await t.test('editing cannot take more stock than exists, and cancelled invoices are locked', async () => {
    const before = await stockOf(pen);
    const inv = await mk({ doc_type: 'gstInvoice', cash_customer: true, lines: [line({ item_id: pen, name: 'Pen', qty: 1, rate: 10000 })] });
    await assert.rejects(edit(inv.id, { cash_customer: true, lines: [line({ item_id: pen, name: 'Pen', qty: before + 50, rate: 10000 })] }), /Not enough stock/);
    assert.equal(await stockOf(pen), before - 1);                       // failed edit left stock untouched
    await tx((c) => cancelInvoice(c, { biz: b, userId: u.id, id: inv.id, reason: 'test cancel' }));
    await assert.rejects(edit(inv.id, { cash_customer: true, lines: [line({ item_id: pen, name: 'Pen', qty: 1, rate: 10000 })] }), /cancelled and locked/);
  });

  const supplier = await mkParty('Mehta Wholesale', { type: 'supplier' });
  const ink = await mkItem('Ink', 0);
  const P = (o) => ({ bill_no: 'B-1', gst_enabled: true, notes: '', supplier_name: '', lines: [{ item_id: ink, name: 'Ink', unit: 'pcs', hsn: '', gst_slab: 18, qty: 100, rate: 500, discount_is_percent: true, discount_value: 0, tax_inclusive: false }], ...o });
  let pid;

  await t.test('purchase bill: stock in, supplier on the record, cost price updated, duplicate bill refused', async () => {
    pid = await tx((c) => purchases.createPurchase(c, { biz: b, userId: u.id, body: P({ supplier_id: supplier, amount_paid: 20000 }) }));
    const p = await purchases.loadPurchase({ query: q }, b.id, pid);
    assert.equal(p.supplier_name, 'Mehta Wholesale'); assert.equal(p.grand_total, 59000); assert.equal(p.payment_status, 'partial'); assert.equal(p.balance_due, 39000);
    assert.equal(await stockOf(ink), 100);
    assert.equal(Number((await q('SELECT purchase_price FROM items WHERE id=$1', [ink])).rows[0].purchase_price), 500);
    await assert.rejects(tx((c) => purchases.createPurchase(c, { biz: b, userId: u.id, body: P({ supplier_id: supplier }) })), /already recorded/);
    const second = await tx((c) => purchases.createPurchase(c, { biz: b, userId: u.id, body: P({ supplier_id: supplier, bill_no: 'B-2' }) }));   // a different bill number is fine
    assert.equal(await stockOf(ink), 200);
    await tx((c) => purchases.cancelPurchase(c, { biz: b, userId: u.id, id: second, reason: 'entered twice' }));
    assert.equal(await stockOf(ink), 100);
  });

  await t.test('editing a purchase swaps the stock and totals; selling the stock first blocks a reduction', async () => {
    await tx((c) => purchases.updatePurchase(c, { biz: b, userId: u.id, id: pid, body: P({ supplier_id: supplier, amount_paid: 20000, lines: [{ ...P().lines[0], qty: 150 }] }) }));
    assert.equal(await stockOf(ink), 150);
    assert.equal((await purchases.loadPurchase({ query: q }, b.id, pid)).grand_total, 88500);
    await mk({ doc_type: 'gstInvoice', cash_customer: true, lines: [line({ item_id: ink, name: 'Ink', qty: 120, rate: 1000 })] });   // 30 left
    await assert.rejects(tx((c) => purchases.updatePurchase(c, { biz: b, userId: u.id, id: pid, body: P({ supplier_id: supplier, amount_paid: 20000, lines: [{ ...P().lines[0], qty: 50 }] }) })), /negative/);
    assert.equal(await stockOf(ink), 30);
    const hist = (await purchases.loadPurchase({ query: q }, b.id, pid)).history.map((h) => h.action);
    assert.ok(hist.includes('edit') && hist.includes('create'));
  });

  await t.test('paying a purchase bill moves it to paid and refuses overpayment', async () => {
    const due = (await purchases.loadPurchase({ query: q }, b.id, pid)).balance_due;
    await assert.rejects(tx((c) => purchases.payPurchase(c, { biz: b, userId: u.id, id: pid, amount: due + 1 })), /still due/);
    await tx((c) => purchases.payPurchase(c, { biz: b, userId: u.id, id: pid, amount: due }));
    assert.equal((await purchases.loadPurchase({ query: q }, b.id, pid)).payment_status, 'paid');
    const list = await purchases.listPurchases({ query: q }, b.id, {});
    assert.equal(list.purchases.length, 1); assert.equal(list.totals.payable, 0);
  });

  await t.test('profit & loss says whether anything was recorded, and shows purchases for information', async () => {
    const empty = await fin.profitLoss({ query: q }, b, { from: '2020-01-01', to: '2020-01-31' });
    assert.equal(empty.has_data, false); assert.equal(empty.sales, 0);
    const today = new Date().toISOString().slice(0, 10);
    const now = await fin.profitLoss({ query: q }, b, { from: `${today.slice(0, 8)}01`, to: today });
    assert.equal(now.has_data, true); assert.ok(now.purchases_bought > 0);
  });

  await t.test('exports: purchase register, sales register and customer list', async () => {
    const today = new Date().toISOString().slice(0, 10);
    const range = { from: `${today.slice(0, 8)}01`, to: today };
    const pr = await exporter.table({ query: q }, b, 'purchases', range);
    assert.equal(pr.rows.length, 1); assert.equal(pr.rows[0][2], 'Mehta Wholesale');
    assert.ok((await exporter.table({ query: q }, b, 'invoices', range)).rows.length >= 3);
    const pt = await exporter.table({ query: q }, b, 'parties', range);
    assert.ok(pt.rows.some((r) => r[0] === 'Sharma'));
    assert.ok(exporter.render(pr, 'xlsx'));
  });

  const sheet = (rows) => b64(writeXlsx([{ name: 'Items', rows }]));
  await t.test('template downloads, reads back, and imports cleanly', async () => {
    const tpl = readXlsx(importer.templateFile('items'))[0].rows;
    assert.equal(tpl[0][0], 'Name*');
    const a = await importer.analyse({ query: q }, b, 'items', { fileBase64: b64(importer.templateFile('items')), fileName: 't.xlsx' });
    assert.equal(a.summary.ok, 1);                                         // the example row is a valid row
  });

  await t.test('items import: preview flags bad rows, commit writes only good ones, update mode updates', async () => {
    const hdr = ['Name*', 'HSN', 'Purchase price (Rs)', 'Selling price (Rs)', 'GST %', 'Opening stock'];
    const file = { fileBase64: sheet([hdr, ['Marker', '9608', 8, 12, 18, 50], ['', '9608', 1, 2, 18, 1], ['Bad price', '', 'abc', 5, 18, 0], ['Marker', '', 1, 1, 5, 1], ['Pen', '', 9, 20, 18, 0], ['Bad hsn', '12', 1, 2, 5, 0]]), fileName: 'items.xlsx' };
    const a = await importer.analyse({ query: q }, b, 'items', file);
    assert.deepEqual(a.rows.map((r) => r.status), ['ok', 'error', 'error', 'duplicate', 'exists', 'error']);
    assert.match(a.rows[1].errors[0], /Name is required/); assert.match(a.rows[2].errors[0], /Purchase price must be a number/);
    const r = await tx((c) => importer.commit(c, { biz: b, userId: u.id, type: 'items', file, mode: 'skip' }));
    assert.deepEqual([r.created, r.updated, r.skipped], [1, 0, 5]);
    assert.equal(r.problems.length, 5);                                    // every skipped row is explained
    const m = (await q(`SELECT id, purchase_price, selling_price FROM items WHERE name='Marker'`)).rows[0];
    assert.deepEqual([Number(m.purchase_price), Number(m.selling_price)], [800, 1200]); assert.equal(await stockOf(m.id), 50);
    const r2 = await tx((c) => importer.commit(c, { biz: b, userId: u.id, type: 'items', file: { ...file, fileBase64: sheet([hdr, ['Pen', '', 9, 20, 18, 0]]) }, mode: 'update' }));
    assert.deepEqual([r2.created, r2.updated], [0, 1]);
    assert.equal(Number((await q(`SELECT selling_price FROM items WHERE id=$1`, [pen])).rows[0].selling_price), 2000);
  });

  await t.test('parties import: validates GSTIN/phone/state, signs the balance, accepts CSV', async () => {
    const hdr = ['Name*', 'Type', 'Phone', 'GSTIN', 'State', 'Opening balance (Rs)', 'Balance type'];
    const file = { fileBase64: b64(writeXlsx([{ name: 'P', rows: [hdr, ['Verma Stores', 'customer', '9876543210', '', 'Uttarakhand', 500, 'to receive'], ['Gupta Supplies', 'supplier', '9876543211', '', 'Delhi', 300, 'to pay'], ['Bad', 'friend', '12', '27AAAAA0000A1Z', 'Atlantis', -5, 'maybe']] }])), fileName: 'p.xlsx' };
    const a = await importer.analyse({ query: q }, b, 'parties', file);
    assert.deepEqual(a.rows.map((r) => r.status), ['ok', 'ok', 'error']);
    assert.ok(a.rows[2].errors.length >= 5);
    const r = await tx((c) => importer.commit(c, { biz: b, userId: u.id, type: 'parties', file }));
    assert.equal(r.created, 2);
    const bal = (await q(`SELECT name, opening_balance FROM parties WHERE name IN ('Verma Stores','Gupta Supplies') ORDER BY name`)).rows.map((x) => [x.name, Number(x.opening_balance)]);
    assert.deepEqual(bal, [['Gupta Supplies', -30000], ['Verma Stores', 50000]]);
    const csv = Buffer.from('Name,Phone\nCsv Person,9000000001\n').toString('base64');
    assert.equal((await importer.analyse({ query: q }, b, 'parties', { fileBase64: csv, fileName: 'p.csv' })).summary.ok, 1);
    await assert.rejects(importer.analyse({ query: q }, b, 'parties', { fileBase64: csv, fileName: 'p.pdf' }), /\.xlsx or \.csv/);
    await assert.rejects(importer.analyse({ query: q }, b, 'parties', { fileBase64: Buffer.from('Foo,Bar\n1,2\n').toString('base64'), fileName: 'x.csv' }), /Name/);
  });

  await t.test('full export: every sheet is there and the Items/Parties sheets import back (also into an empty account)', async () => {
    const fullExport = require('../src/services/fullExport');
    const { file, counts } = await fullExport.build({ query: q }, b);
    const sheets = readXlsx(file);
    assert.deepEqual(sheets.map((x) => x.name), ['Items', 'Parties', 'Sales Invoices', 'Sales Invoice Items', 'Purchases', 'Purchase Items', 'Payments', 'Expenses', 'About']);
    assert.ok(counts.items > 0 && counts.parties > 0);
    const wb = { fileBase64: b64(file), fileName: 'all.xlsx' };
    assert.deepEqual(importer.plan(wb), ['items', 'parties']);
    const p = await importer.previewAll({ query: q }, b, wb);
    assert.equal(p.items.summary.error, 0);
    assert.equal(p.parties.summary.error, 0);
    assert.equal(p.items.summary.exists, counts.items);          // same account: everything already exists
    // into a fresh business
    const { rows: [b2] } = await q(`INSERT INTO businesses (owner_user_id, name, gst_registered, state, state_code, settings) VALUES ($1,'Other',false,'Delhi','07','{}') RETURNING *`, [u.id]);
    const r = await tx((c) => importer.commitAll(c, { biz: b2, userId: u.id, file: wb, mode: 'skip' }));
    assert.equal(r.items.created, counts.items);
    assert.equal(r.parties.created, counts.parties);
    const total = async (biz) => Number((await q(`SELECT COALESCE(SUM(qty_in - qty_out),0) AS n FROM stock_movements WHERE business_id = $1`, [biz])).rows[0].n);
    assert.equal(await total(b2.id), await total(b.id));          // stock on hand carried over as opening stock
    // single-sheet files are detected by their headers
    const one = { fileBase64: b64(writeXlsx([{ name: 'Sheet1', rows: [['Name*', 'Phone', 'GSTIN'], ['X', '9999999999', '']] }])), fileName: 'x.xlsx' };
    assert.deepEqual(importer.plan(one), ['parties']);
    const other = { fileBase64: b64(writeXlsx([{ name: 'A', rows: [['x']] }, { name: 'B', rows: [['y']] }])), fileName: 'x.xlsx' };
    assert.throws(() => importer.plan(other), /No "Items" or "Parties" sheet/);
  });
});
