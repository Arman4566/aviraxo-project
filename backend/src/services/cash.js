/**
 * Cash in hand (Vyapar "Cash In-Hand" screen): opening cash + cash received - cash paid +/- manual adjustments and
 * cash <-> bank transfers. Money is integer paise; everything is derived from the books, nothing is stored twice.
 */
const { badRequest, forbidden } = require('../utils/errors');
const { todayIST } = require('../utils/time');
const { audit } = require('../utils/audit');
const n = (v) => Number(v || 0);

const ISO = /^\d{4}-\d{2}-\d{2}$/;

const KIND_LABEL = {
  add: 'Cash adjustment (added)',
  reduce: 'Cash adjustment (reduced)',
  cash_to_bank: 'Bank transfer (cash to bank)',
  bank_to_cash: 'Bank transfer (bank to cash)',
};
const SIGN = { add: 1, bank_to_cash: 1, reduce: -1, cash_to_bank: -1 };

async function cashInHand(db, business, { limit = 200 } = {}) {
  const opening = Number.isFinite(business.settings?.openingBalances?.cash) ? business.settings.openingBalances.cash : 0;
  const { rows } = await db.query(
    `SELECT * FROM (
        SELECT 'payment' AS type, p.id, p.payment_date AS entry_date, p.created_at,
               CASE WHEN p.direction = 'in' THEN 'Sale - ' || COALESCE(pt.name, 'Cash Sale') ELSE 'Paid - ' || COALESCE(pt.name, 'Supplier') END AS label,
               CASE WHEN p.direction = 'in' THEN p.amount ELSE -p.amount END AS amount
          FROM payments p LEFT JOIN parties pt ON pt.id = p.party_id
         WHERE p.business_id = $1 AND lower(p.mode) = 'cash'
        UNION ALL
        SELECT 'expense', e.id, e.entry_date, e.created_at,
               CASE WHEN e.kind = 'income' THEN 'Income - ' ELSE 'Expense - ' END || COALESCE(NULLIF(e.note, ''), e.category),
               CASE WHEN e.kind = 'income' THEN e.amount ELSE -e.amount END
          FROM expenses e WHERE e.business_id = $1 AND lower(e.mode) = 'cash'
        UNION ALL
        SELECT 'adjustment', a.id, a.entry_date, a.created_at,
               CASE a.kind WHEN 'add' THEN 'Cash adjustment (added)' WHEN 'reduce' THEN 'Cash adjustment (reduced)'
                           WHEN 'cash_to_bank' THEN 'Bank transfer (cash to bank)' ELSE 'Bank transfer (bank to cash)' END
               || CASE WHEN a.note <> '' THEN ' - ' || a.note ELSE '' END,
               CASE WHEN a.kind IN ('add','bank_to_cash') THEN a.amount ELSE -a.amount END
          FROM cash_adjustments a WHERE a.business_id = $1
     ) x ORDER BY entry_date DESC, created_at DESC, id DESC LIMIT $2`, [business.id, limit]);
  const { rows: [t] } = await db.query(
    `SELECT COALESCE(SUM(v), 0) AS total FROM (
        SELECT CASE WHEN direction = 'in' THEN amount ELSE -amount END AS v FROM payments WHERE business_id = $1 AND lower(mode) = 'cash'
        UNION ALL SELECT CASE WHEN kind = 'income' THEN amount ELSE -amount END FROM expenses WHERE business_id = $1 AND lower(mode) = 'cash'
        UNION ALL SELECT CASE WHEN kind IN ('add','bank_to_cash') THEN amount ELSE -amount END FROM cash_adjustments WHERE business_id = $1
     ) y`, [business.id]);
  return {
    opening,
    balance: opening + n(t.total),
    transactions: rows.map((r) => ({ type: r.type, id: r.id, label: r.label, date: r.entry_date, amount: n(r.amount) })),
  };
}

/** kind: add | reduce (fix the drawer count) | cash_to_bank | bank_to_cash. */
async function adjustCash(c, { biz, userId, kind, amount, note, entryDate }) {
  if (!KIND_LABEL[kind]) throw badRequest('Unknown cash adjustment');
  const date = entryDate || todayIST();
  if (!ISO.test(date)) throw badRequest('Use YYYY-MM-DD');
  const lock = biz.settings?.booksLockedUntil;
  if (typeof lock === 'string' && ISO.test(lock) && date <= lock) throw forbidden(`Books are locked until ${lock}`);
  if (SIGN[kind] < 0) {
    const cur = await cashInHand(c, biz, { limit: 1 });
    if (amount > cur.balance) throw badRequest(`Only ${(cur.balance / 100).toFixed(2)} cash is in hand`);
  }
  const { rows } = await c.query(
    `INSERT INTO cash_adjustments (business_id, entry_date, kind, amount, note, created_by) VALUES ($1,$2,$3,$4,$5,$6) RETURNING id`,
    [biz.id, date, kind, amount, note || '', userId]);
  await audit(c, { businessId: biz.id, userId, entity: 'cash_adjustment', entityId: rows[0].id, action: 'create', details: { kind, amount } });
  return rows[0].id;
}

module.exports = { cashInHand, adjustCash, KIND_LABEL };
