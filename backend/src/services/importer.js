/**
 * Excel / CSV import for items and parties: a downloadable template, a preview that reports every row's problems,
 * and a commit that only writes the rows that passed. Nothing is silently dropped: each skipped row is returned with its reason.
 * The file is re-read on commit (no server-side session), so what is previewed is exactly what is imported.
 */
const { writeXlsx, readXlsx, parseCsv } = require('../utils/xlsx');
const { badRequest } = require('../utils/errors');
const { stateCodeFromName } = require('../utils/states');
const { isValidGstin } = require('../utils/invoiceMath');
const { audit } = require('../utils/audit');
const packaging = require('./packaging');

const MAX_ROWS = 2000;

const SPECS = {
  items: {
    sheet: 'Items',
    columns: [
      ['name', 'Name*', ['name', 'item', 'item name', 'product', 'product name']],
      ['sku', 'SKU', ['sku', 'item code', 'code']],
      ['category', 'Category', ['category', 'group']],
      ['unit', 'Unit', ['unit', 'uom', 'base unit']],
      ['hsn', 'HSN', ['hsn', 'hsn code', 'hsn/sac']],
      ['barcode', 'Barcode', ['barcode', 'ean']],
      ['purchase_price', 'Purchase price (Rs)', ['purchase price', 'cost', 'cost price', 'purchase rate', 'purchase price rs']],
      ['selling_price', 'Selling price (Rs)', ['selling price', 'price', 'sale price', 'mrp', 'rate', 'selling price rs']],
      ['gst_rate', 'GST %', ['gst', 'gst %', 'gst rate', 'tax %']],
      ['stock', 'Opening stock', ['opening stock', 'stock', 'quantity', 'qty']],
      ['low_stock', 'Low stock alert', ['low stock', 'low stock alert', 'min stock', 'reorder level']],
    ],
    example: ['Blue pen', 'PEN-01', 'Stationery', 'pcs', '9608', '8901234567890', 8, 12, 18, 100, 20],
    notes: [
      'Fill one item per row, starting under the header. Name is required.',
      'Prices are in rupees (for example 12.50). GST % is a number such as 5, 12, 18 or 28.',
      'Opening stock is in pieces. Existing items (same name) are skipped, or updated when you choose "update".',
    ],
  },
  parties: {
    sheet: 'Parties',
    columns: [
      ['name', 'Name*', ['name', 'party', 'party name', 'customer', 'customer name', 'supplier']],
      ['type', 'Type', ['type', 'party type']],
      ['phone', 'Phone', ['phone', 'mobile', 'contact', 'phone no']],
      ['email', 'Email', ['email', 'e-mail']],
      ['gstin', 'GSTIN', ['gstin', 'gst no', 'gst number']],
      ['state', 'State', ['state']],
      ['billing_address', 'Billing address', ['billing address', 'address']],
      ['shipping_address', 'Shipping address', ['shipping address']],
      ['opening_balance', 'Opening balance (Rs)', ['opening balance', 'balance', 'opening balance rs']],
      ['balance_type', 'Balance type', ['balance type', 'dr/cr', 'to receive/to pay']],
      ['credit_limit', 'Credit limit (Rs)', ['credit limit']],
      ['payment_term', 'Payment terms', ['payment terms', 'payment term', 'terms']],
    ],
    example: ['Sharma Traders', 'customer', '9876543210', 'sharma@example.com', '', 'Uttarakhand', 'Haldwani', '', 5000, 'to receive', 0, 'Immediate'],
    notes: [
      'Type is customer, supplier or both. Name is required.',
      'Opening balance is in rupees; Balance type is "to receive" (they owe you) or "to pay" (you owe them).',
      'GSTIN is checked against the official format and checksum when given.',
    ],
  },
};

const SHEET_NAMES = {
  items: ['Items', 'Item Details', 'Products', 'Item'],
  parties: ['Parties', 'Party Details', 'Customers', 'Party'],
};
const norm = (s) => String(s ?? '').toLowerCase().replace(/[^a-z0-9%/]+/g, ' ').trim();

function templateFile(type) {
  const spec = SPECS[type];
  if (!spec) throw badRequest('Unknown import type');
  return writeXlsx([
    { name: spec.sheet, rows: [spec.columns.map((c) => c[1]), spec.example] },
    { name: 'Instructions', rows: [['How to use this template'], ...spec.notes.map((n) => [n]), ['Delete the example row before importing.']] },
  ]);
}

/** Reads the first sheet (or CSV) into [{row, values:{field: raw}}] using the header row; reports unknown headers. */
function readTable(type, { fileBase64, fileName }) {
  const spec = SPECS[type];
  if (!spec) throw badRequest('Unknown import type');
  const name = String(fileName || '').toLowerCase();
  const buf = Buffer.from(String(fileBase64 || ''), 'base64');
  if (!buf.length) throw badRequest('The file is empty');
  let rows;
  if (name.endsWith('.csv')) rows = parseCsv(buf.toString('utf8'), { maxRows: MAX_ROWS + 1 });
  else if (name.endsWith('.xlsx')) {
    try {
      const sheets = readXlsx(buf, { maxRows: MAX_ROWS + 1 });
      // A multi-sheet workbook (our full export, or another app's) is read from the sheet for this type; otherwise the first sheet.
      const want = SHEET_NAMES[type].map(norm);
      const hit = sheets.find((sh) => want.includes(norm(sh.name)));
      if (!hit && sheets.length > 1) throw badRequest(`No "${spec.sheet}" sheet found in this workbook`);
      rows = (hit || sheets[0] || { rows: [] }).rows;
    } catch (e) { if (e.status) throw e; throw badRequest('Could not read this Excel file. Save it as .xlsx and try again.'); }
  } else throw badRequest('Use an .xlsx or .csv file');
  if (!rows.length) throw badRequest('The file has no rows');
  const header = rows[0].map(norm);
  const map = new Map();                         // column index -> field
  spec.columns.forEach(([field, label, aliases]) => {
    const names = [norm(label.replace('*', '')), ...aliases.map(norm)];
    const idx = header.findIndex((h) => names.includes(h));
    if (idx >= 0) map.set(idx, field);
  });
  if (![...map.values()].includes('name')) throw badRequest('Could not find a "Name" column in the first row. Use the template from Download template.');
  const unknown = header.filter((h, i) => h && !map.has(i));
  if (rows.length - 1 > MAX_ROWS) throw badRequest(`Too many rows. Import up to ${MAX_ROWS} rows at a time.`);
  const out = [];
  rows.slice(1).forEach((r, i) => {
    const values = {};
    map.forEach((field, idx) => { values[field] = r[idx] === undefined || r[idx] === null ? '' : r[idx]; });
    if (Object.values(values).every((v) => String(v).trim() === '')) return;        // blank line
    out.push({ row: i + 2, values });
  });
  return { rows: out, ignored_columns: unknown };
}

const num = (v) => {
  if (typeof v === 'number') return v;
  const s = String(v ?? '').replace(/[₹,\s]/g, '');
  if (s === '') return null;
  return /^-?\d+(\.\d+)?$/.test(s) ? Number(s) : NaN;
};
const paise = (rs) => Math.round(rs * 100);

function checkItem(v) {
  const errors = [];
  const name = String(v.name || '').trim();
  if (!name) errors.push('Name is required');
  if (name.length > 300) errors.push('Name is too long');
  const pp = num(v.purchase_price), sp = num(v.selling_price), gst = num(v.gst_rate), stock = num(v.stock), low = num(v.low_stock);
  for (const [label, n] of [['Purchase price', pp], ['Selling price', sp], ['Opening stock', stock], ['Low stock alert', low]]) {
    if (Number.isNaN(n)) errors.push(`${label} must be a number`);
    else if (n !== null && n < 0) errors.push(`${label} cannot be negative`);
  }
  if (Number.isNaN(gst) || (gst !== null && (gst < 0 || gst > 100))) errors.push('GST % must be a number between 0 and 100');
  const hsn = String(v.hsn || '').trim();
  if (hsn && !/^\d{4,8}$/.test(hsn)) errors.push('HSN must be 4 to 8 digits');
  return {
    errors,
    clean: {
      name, sku: String(v.sku || '').trim().slice(0, 60), category: String(v.category || '').trim().slice(0, 80),
      unit: String(v.unit || 'pcs').trim().slice(0, 20) || 'pcs', hsn, barcode: String(v.barcode || '').trim().slice(0, 60),
      purchase_price: pp ? paise(pp) : 0, selling_price: sp ? paise(sp) : 0, gst_rate: gst || 0,
      stock: stock || 0, low_stock: Math.round(low || 0),
    },
  };
}

function checkParty(v) {
  const errors = [];
  const name = String(v.name || '').trim();
  if (!name) errors.push('Name is required');
  const t = norm(v.type) || 'customer';
  const type = ['customer', 'supplier', 'both'].includes(t) ? t : null;
  if (!type) errors.push('Type must be customer, supplier or both');
  const phone = String(v.phone || '').replace(/[\s-]/g, '');
  if (phone && !/^\+?\d{7,15}$/.test(phone)) errors.push('Phone must be 7 to 15 digits');
  const email = String(v.email || '').trim();
  if (email && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) errors.push('Email is not valid');
  const gstin = String(v.gstin || '').trim().toUpperCase();
  if (gstin && !isValidGstin(gstin)) errors.push('GSTIN is not valid');
  const state = String(v.state || '').trim();
  if (state && !stateCodeFromName(state)) errors.push(`State "${state}" is not recognised`);
  const ob = num(v.opening_balance), cl = num(v.credit_limit);
  if (Number.isNaN(ob) || (ob !== null && ob < 0)) errors.push('Opening balance must be a positive number (use Balance type for direction)');
  if (Number.isNaN(cl) || (cl !== null && cl < 0)) errors.push('Credit limit must be a number');
  const bt = norm(v.balance_type);
  if (bt && !['to receive', 'to pay', 'dr', 'cr', 'receive', 'pay'].includes(bt)) errors.push('Balance type must be "to receive" or "to pay"');
  const toPay = ['to pay', 'cr', 'pay'].includes(bt);
  return {
    errors,
    clean: {
      name, type: type || 'customer', phone, email, gstin, gst_registered: !!gstin, state,
      billing_address: String(v.billing_address || '').trim().slice(0, 500), shipping_address: String(v.shipping_address || '').trim().slice(0, 500),
      opening_balance: ob ? (toPay ? -paise(ob) : paise(ob)) : 0, credit_limit: cl ? paise(cl) : 0,
      payment_term: String(v.payment_term || 'Immediate').trim().slice(0, 40) || 'Immediate',
    },
  };
}

const lower = (s) => String(s).trim().toLowerCase();

/** Validates every row against the file itself (duplicates) and the existing data. Returns rows with status ok | error | exists | duplicate. */
async function analyse(db, biz, type, file) {
  const { rows, ignored_columns } = readTable(type, file);
  const table = type === 'items' ? 'items' : 'parties';
  const { rows: existing } = await db.query(`SELECT id, name FROM ${table} WHERE business_id = $1 AND is_active`, [biz.id]);
  const byName = new Map(existing.map((e) => [lower(e.name), e.id]));
  const seen = new Set();
  const out = rows.map((r) => {
    const { errors, clean } = type === 'items' ? checkItem(r.values) : checkParty(r.values);
    let status = 'ok';
    if (errors.length) status = 'error';
    else if (seen.has(lower(clean.name))) { status = 'duplicate'; errors.push('Appears more than once in this file'); }
    else if (byName.has(lower(clean.name))) status = 'exists';
    seen.add(lower(clean.name));
    return { row: r.row, status, errors, existing_id: byName.get(lower(clean.name)) || null, data: clean };
  });
  const count = (s) => out.filter((r) => r.status === s).length;
  return { type, rows: out, ignored_columns, summary: { total: out.length, ok: count('ok'), exists: count('exists'), duplicate: count('duplicate'), error: count('error') } };
}

/** Which kinds of records a file holds: named sheets in a workbook, or a guess from the headers of a single sheet / CSV. */
function plan({ fileBase64, fileName }) {
  const name = String(fileName || '').toLowerCase();
  const buf = Buffer.from(String(fileBase64 || ''), 'base64');
  if (!buf.length) throw badRequest('The file is empty');
  let sheets;
  if (name.endsWith('.csv')) sheets = [{ name: '', rows: parseCsv(buf.toString('utf8'), { maxRows: 5 }) }];
  else if (name.endsWith('.xlsx')) {
    try { sheets = readXlsx(buf, { maxRows: 5 }); } catch { throw badRequest('Could not read this Excel file. Save it as .xlsx and try again.'); }
  } else throw badRequest('Use an .xlsx or .csv file');
  const types = Object.keys(SPECS).filter((t) => sheets.some((sh) => SHEET_NAMES[t].map(norm).includes(norm(sh.name))));
  if (types.length) return types;
  if (sheets.length === 1) {
    const header = (sheets[0].rows[0] || []).map(norm);
    const partyish = ['gstin', 'phone', 'mobile', 'email', 'balance', 'opening balance', 'billing address', 'party name', 'customer name'];
    return [header.some((h) => partyish.includes(h)) && !header.includes('selling price') ? 'parties' : 'items'];
  }
  throw badRequest('No "Items" or "Parties" sheet found. Export from Aviraxo, or use the template from Download template.');
}

async function previewAll(db, biz, file) {
  const out = { items: null, parties: null };
  for (const t of plan(file)) out[t] = await preview(db, biz, t, file);
  return out;
}

async function commitAll(c, { biz, userId, file, mode }) {
  const out = { items: null, parties: null };
  for (const t of plan(file)) out[t] = await commit(c, { biz, userId, type: t, file, mode });
  return out;
}

async function preview(db, biz, type, file) {
  const a = await analyse(db, biz, type, file);
  return { ...a, rows: a.rows.slice(0, 300) };         // the screen shows the first 300; commit uses all
}

async function commit(c, { biz, userId, type, file, mode = 'skip' }) {
  const a = await analyse(c, biz, type, file);
  let created = 0, updated = 0, skipped = 0;
  const problems = [];
  for (const r of a.rows) {
    if (r.status === 'error' || r.status === 'duplicate') { skipped++; problems.push({ row: r.row, message: r.errors.join('; ') }); continue; }
    if (r.status === 'exists' && mode !== 'update') { skipped++; problems.push({ row: r.row, message: 'Already exists (skipped)' }); continue; }
    const d = r.data;
    if (type === 'items') {
      if (r.status === 'exists') {
        await c.query(
          `UPDATE items SET sku=COALESCE(NULLIF($3,''),sku), category=COALESCE(NULLIF($4,''),category), unit=$5, hsn=COALESCE(NULLIF($6,''),hsn),
              barcode=COALESCE(NULLIF($7,''),barcode), purchase_price=$8, selling_price=$9, gst_rate=$10, gst_enabled=($10 > 0), low_stock_level=$11, updated_at=now()
            WHERE id=$1 AND business_id=$2`,
          [r.existing_id, biz.id, d.sku, d.category, d.unit, d.hsn, d.barcode, d.purchase_price, d.selling_price, d.gst_rate, d.low_stock]);
        updated++;
      } else {
        const { rows } = await c.query(
          `INSERT INTO items (business_id, name, sku, category, unit, hsn, barcode, purchase_price, selling_price, gst_rate, gst_enabled, low_stock_level, packaging)
           VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13::jsonb) RETURNING id`,
          [biz.id, d.name, d.sku, d.category, d.unit, d.hsn, d.barcode, d.purchase_price, d.selling_price, d.gst_rate, d.gst_rate > 0, d.low_stock,
           JSON.stringify(packaging.normalize(null))]);
        if (d.stock > 0) {
          await c.query(`INSERT INTO stock_movements (business_id, item_id, qty_in, reason, ref_type, ref_id, created_by) VALUES ($1,$2,$3,'opening','item',$2,$4)`,
            [biz.id, rows[0].id, d.stock, userId]);
        }
        created++;
      }
    } else if (r.status === 'exists') {
      await c.query(
        `UPDATE parties SET type=$3, phone=COALESCE(NULLIF($4,''),phone), email=COALESCE(NULLIF($5,''),email), gstin=COALESCE(NULLIF($6,''),gstin), gst_registered=gst_registered OR $7,
            state=COALESCE(NULLIF($8,''),state), billing_address=COALESCE(NULLIF($9,''),billing_address), credit_limit=$10, payment_term=$11, updated_at=now()
          WHERE id=$1 AND business_id=$2`,
        [r.existing_id, biz.id, d.type, d.phone, d.email, d.gstin, d.gst_registered, d.state, d.billing_address, d.credit_limit, d.payment_term]);
      updated++;
    } else {
      await c.query(
        `INSERT INTO parties (business_id, name, phone, email, type, gst_registered, gstin, state, billing_address, shipping_address, opening_balance, credit_limit, payment_term)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13)`,
        [biz.id, d.name, d.phone, d.email, d.type, d.gst_registered, d.gstin, d.state, d.billing_address, d.shipping_address, d.opening_balance, d.credit_limit, d.payment_term]);
      created++;
    }
  }
  await audit(c, { businessId: biz.id, userId, entity: 'import', entityId: null, action: type, details: { created, updated, skipped, file: String(file.fileName || '').slice(0, 100) } });
  return { created, updated, skipped, problems: problems.slice(0, 200) };
}

module.exports = { plan, previewAll, commitAll, SPECS, templateFile, readTable, preview, commit, analyse };
