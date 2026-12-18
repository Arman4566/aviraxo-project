// Vyapar-style features on real PostgreSQL: cess, TCS/TDS, E-Way, payment terms, batch fields, godowns + transfer, cash in hand.
//   TEST_DB=aviraxo_it npm test      (needs db/schema.sql, phase2-4.sql applied; tables are wiped first)
const test = require('node:test');
const assert = require('node:assert/strict');
const { PsqlSession, withTransaction } = require('./helpers/psqlClient');
const { createInvoice, cancelInvoice, editInvoice, loadInvoice } = require('../src/services/invoices');
const { recordPayment } = require('../src/services/payments');
const godowns = require('../src/services/godowns');
const cash = require('../src/services/cash');
const { computeLine, computeInvoice } = require('../src/utils/invoiceMath');

const DB = process.env.TEST_DB;
const skip = DB ? false : 'set TEST_DB to run';

test('maths: 319 + 18% GST = 376.42 (rate typed with tax)', () => {
  const r = computeLine({ qty: 1, rate: 37642, gst_slab: 18, tax_inclusive: true }, { gstEnabled: true, interstate: false });
  assert.deepEqual([r.taxable_value, r.tax_amount, r.line_total], [31900, 5742, 37642]);
});
test('maths: cess, TCS and TDS', () => {
  const r = computeInvoice([{ qty: 2, rate: 100000, gst_slab: 18, cess_rate: 12, additional_cess: 500 }],
    { gstEnabled: true, interstate: false, tcsRate: 1, tdsRate: 2 });
  assert.equal(r.cess_total, 24500);
  assert.equal(r.tcs_amount, 2605);                       // 1% of 260500
  assert.equal(r.tds_amount, 4000);                       // 2% of taxable 200000
  assert.equal(r.grand_total, 260500 + 2605 - 4000);
});
test('maths: no cess when GST is off', () => {
  const r = computeLine({ qty: 1, rate: 10000, gst_slab: 18, cess_rate: 10, additional_cess: 100 }, { gstEnabled: false, interstate: false });
  assert.deepEqual([r.cess_amount, r.line_total], [0, 10000]);
});

test('Vyapar features on PostgreSQL', { skip }, async (t) => {
  const s = new PsqlSession(DB);
  t.after(() => s.close());
  const q = (text, params) => s.query(text, params);
  const tx = (fn) => withTransaction(s, fn);
  await s.run('TRUNCATE users, businesses, parties, items, invoices, payments, audit_logs, godowns, cash_adjustments RESTART IDENTITY CASCADE');
  const { rows: [u] } = await q(`INSERT INTO users (firebase_uid, email) VALUES ('v1','a@b.c') RETURNING id`);
  const mkBiz = async (settings) => (await q(
    `INSERT INTO businesses (owner_user_id, name, gst_registered, gstin, state, state_code, settings)
     VALUES ($1,'Shop',true,'27AAPFU0939F1ZV','Maharashtra','27',$2::jsonb) RETURNING *`, [u.id, JSON.stringify(settings)])).rows[0];
  const base = (o) => ({ doc_type: 'gstInvoice', cash_customer: true, payment_method: 'Cash', gst_enabled: true, notes: '', terms: '', tcs_rate: 0, tds_rate: 0, lines: [], ...o });
  const ln = (o) => ({ unit: 'pcs', hsn: '', gst_slab: 18, discount_is_percent: true, discount_value: 0, tax_inclusive: false, mrp: 0, batch_no: '', model_no: '', size: '', cess_rate: 0, additional_cess: 0, ...o });
  let biz = await mkBiz({ enableTcs: true, enableTds: true, godownManagement: true });
  const mk = (o) => tx((c) => createInvoice(c, { biz, userId: u.id, body: base(o) }).then((id) => loadInvoice(c, biz.id, id)));
  const { rows: [item] } = await q(`INSERT INTO items (business_id, name, selling_price, gst_rate, gst_enabled) VALUES ($1,'Choco',31900,18,true) RETURNING id`, [biz.id]);
  await q(`INSERT INTO stock_movements (business_id, item_id, qty_in, reason) VALUES ($1,$2,10,'opening')`, [biz.id, item.id]);

  await t.test('batch, MRP, dates, cess, E-Way, TCS saved on the invoice', async () => {
    const inv = await mk({ e_way_bill_no: '123456789012', tcs_rate: 1, reverse_charge: true, payment_terms: 'Net 30', payment_method: 'Credit', cash_customer: false,
      party_id: (await q(`INSERT INTO parties (business_id, name, state) VALUES ($1,'Gupta','Maharashtra') RETURNING id`, [biz.id])).rows[0].id,
      lines: [ln({ item_id: item.id, name: 'Choco', qty: 1, rate: 37642, tax_inclusive: true, mrp: 31900, batch_no: 'B1', mfg_date: '2026-01-01', exp_date: '2027-01-01', cess_rate: 0, additional_cess: 1000 })] });
    assert.equal(inv.lines[0].batch_no, 'B1');
    assert.equal(inv.lines[0].mrp, 31900);
    assert.equal(inv.lines[0].taxable_value, 31900);
    assert.equal(inv.lines[0].cess_amount, 1000);
    assert.equal(inv.cess_total, 1000);
    assert.equal(inv.e_way_bill_no, '123456789012');
    assert.equal(inv.reverse_charge, true);
    assert.equal(inv.tcs_amount, Math.round(((37642 + 1000) * 1) / 100));
    assert.equal(inv.grand_total, 37642 + 1000 + inv.tcs_amount);
    assert.equal(String(inv.due_date).slice(0, 10) > String(inv.invoice_date).slice(0, 10), true);   // Net 30 -> a due date was set
  });

  await t.test('TCS / TDS refused when switched off in settings', async () => {
    const off = await mkBiz({});
    await assert.rejects(tx((c) => createInvoice(c, { biz: off, userId: u.id, body: base({ tcs_rate: 1, lines: [ln({ name: 'x', qty: 1, rate: 100 })] }) })), /TCS is switched off/);
    await assert.rejects(tx((c) => createInvoice(c, { biz: off, userId: u.id, body: base({ tds_rate: 1, lines: [ln({ name: 'x', qty: 1, rate: 100 })] }) })), /TDS is switched off/);
  });

  await t.test('composite scheme charges no GST', async () => {
    const comp = await mkBiz({ compositeScheme: true });
    const inv = await tx((c) => createInvoice(c, { biz: comp, userId: u.id, body: base({ lines: [ln({ name: 'x', qty: 1, rate: 10000 })] }) }).then((id) => loadInvoice(c, comp.id, id)));
    assert.equal(inv.tax_total, 0);
    assert.equal(inv.grand_total, 10000);
  });

  await t.test('expiry before manufacture is refused', async () => {
    await assert.rejects(mk({ lines: [ln({ name: 'x', qty: 1, rate: 100, mfg_date: '2026-05-01', exp_date: '2026-01-01' })] }), /expiry date is before/);
  });

  let main, shop2;
  await t.test('godowns: main godown is created, stock is per godown, transfer moves it', async () => {
    const list = await tx((c) => godowns.list(c, biz.id));
    main = list.find((g) => g.is_default);
    assert.equal(main.name, 'Main Godown');
    shop2 = await tx((c) => godowns.create(c, { biz, userId: u.id, name: 'Shop 2' }));
    await assert.rejects(tx((c) => godowns.create(c, { biz, userId: u.id, name: 'shop 2' })), /already exists/);
    // 1 unit sold earlier from main (the first test); 9 left in main, 0 in Shop 2
    await tx((c) => godowns.transfer(c, { biz, userId: u.id, fromId: main.id, toId: shop2.id, itemId: item.id, qty: 4, note: '' }));
    const stock = await tx((c) => godowns.stockByGodown(c, biz.id, { itemId: item.id }));
    const by = Object.fromEntries(stock.map((r) => [r.godown_name, Number(r.qty)]));
    assert.deepEqual(by, { 'Main Godown': 5, 'Shop 2': 4 });
    const { rows: [tot] } = await q('SELECT SUM(qty_in - qty_out) AS s FROM stock_movements WHERE item_id = $1', [item.id]);
    assert.equal(Number(tot.s), 9);                       // total unchanged
    await assert.rejects(tx((c) => godowns.transfer(c, { biz, userId: u.id, fromId: shop2.id, toId: main.id, itemId: item.id, qty: 5, note: '' })), /Not enough stock/);
    await assert.rejects(tx((c) => godowns.transfer(c, { biz, userId: u.id, fromId: main.id, toId: main.id, itemId: item.id, qty: 1, note: '' })), /two different/);
  });

  await t.test('sale from a godown checks and reduces that godown only; cancel puts it back', async () => {
    await assert.rejects(mk({ godown_id: shop2.id, lines: [ln({ item_id: item.id, name: 'Choco', qty: 5, rate: 31900 })] }), /in Shop 2: 4 in stock/);
    const inv = await mk({ godown_id: shop2.id, lines: [ln({ item_id: item.id, name: 'Choco', qty: 3, rate: 31900 })] });
    assert.equal(inv.godown_name, 'Shop 2');
    let by = Object.fromEntries((await tx((c) => godowns.stockByGodown(c, biz.id, { itemId: item.id }))).map((r) => [r.godown_name, Number(r.qty)]));
    assert.deepEqual(by, { 'Main Godown': 5, 'Shop 2': 1 });
    await tx((c) => cancelInvoice(c, { biz, userId: u.id, id: inv.id, reason: 'test cancel' }));
    by = Object.fromEntries((await tx((c) => godowns.stockByGodown(c, biz.id, { itemId: item.id }))).map((r) => [r.godown_name, Number(r.qty)]));
    assert.deepEqual(by, { 'Main Godown': 5, 'Shop 2': 4 });
  });

  await t.test('editing a godown sale moves stock correctly', async () => {
    const inv = await mk({ godown_id: shop2.id, lines: [ln({ item_id: item.id, name: 'Choco', qty: 2, rate: 31900 })] });
    await tx((c) => editInvoice(c, { biz, userId: u.id, id: inv.id, body: { gst_enabled: true, cash_customer: true, payment_method: 'Cash', notes: '', terms: '', tcs_rate: 0, tds_rate: 0,
      lines: [ln({ item_id: item.id, name: 'Choco', qty: 4, rate: 31900 })] } }));
    const by = Object.fromEntries((await tx((c) => godowns.stockByGodown(c, biz.id, { itemId: item.id }))).map((r) => [r.godown_name, Number(r.qty)]));
    assert.deepEqual(by, { 'Main Godown': 5, 'Shop 2': 0 });
  });

  await t.test('godown with stock cannot be deleted; empty one can', async () => {
    await assert.rejects(tx((c) => godowns.remove(c, { biz, userId: u.id, id: main.id })), /Main Godown cannot/);
    const g3 = await tx((c) => godowns.create(c, { biz, userId: u.id, name: 'Temp' }));
    await tx((c) => godowns.remove(c, { biz, userId: u.id, id: g3.id }));
  });

  await t.test('cash in hand: cash sales count, UPI does not; adjust and bank transfer', async () => {
    const cb = await mkBiz({ openingBalances: { cash: 100000 } });
    const sale = (m) => tx((c) => createInvoice(c, { biz: cb, userId: u.id, body: base({ payment_method: m, gst_enabled: false, lines: [ln({ name: 'x', qty: 1, rate: 50000, gst_slab: 0 })] }) }));
    await sale('Cash'); await sale('UPI');
    let r = await cash.cashInHand({ query: q }, cb);
    assert.equal(r.balance, 150000);                        // 1,000 opening + 500 cash sale
    assert.equal(r.transactions[0].label, 'Sale - Cash Sale');
    await tx((c) => cash.adjustCash(c, { biz: cb, userId: u.id, kind: 'cash_to_bank', amount: 20000, note: '' }));
    await tx((c) => cash.adjustCash(c, { biz: cb, userId: u.id, kind: 'add', amount: 5000, note: 'float' }));
    r = await cash.cashInHand({ query: q }, cb);
    assert.equal(r.balance, 135000);
    await assert.rejects(tx((c) => cash.adjustCash(c, { biz: cb, userId: u.id, kind: 'reduce', amount: 999999, note: '' })), /cash is in hand/);
    const fin = require('../src/services/finance');
    const cb2 = await fin.cashAndBank({ query: q }, cb);
    const acc = Object.fromEntries(cb2.accounts.map((a) => [a.mode, a.balance]));
    assert.equal(acc.cash, 135000);                         // cash screen and the cash & bank report agree
    assert.equal(acc.bank, 20000);
  });
});
