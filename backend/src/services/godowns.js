/**
 * Godowns (stock locations) and stock transfer between them.
 * Stock stays one ledger (stock_movements). A movement with godown_id NULL belongs to the business's default
 * "Main Godown", so every business that never uses godowns keeps working untouched.
 */
const { notFound, badRequest, conflict } = require('../utils/errors');
const { allowsNegativeStock } = require('./itemQueries');
const { audit } = require('../utils/audit');

/** The default godown, created on first use. */
async function ensureMainGodown(c, businessId) {
  const { rows } = await c.query('SELECT * FROM godowns WHERE business_id = $1 AND is_default', [businessId]);
  if (rows[0]) return rows[0];
  const { rows: made } = await c.query(
    `INSERT INTO godowns (business_id, name, is_default) VALUES ($1, 'Main Godown', TRUE)
     ON CONFLICT DO NOTHING RETURNING *`, [businessId]);
  if (made[0]) return made[0];
  const { rows: again } = await c.query('SELECT * FROM godowns WHERE business_id = $1 AND is_default', [businessId]);
  return again[0];
}

async function getGodown(c, businessId, id) {
  const { rows } = await c.query('SELECT * FROM godowns WHERE id = $1 AND business_id = $2 AND is_active', [id, businessId]);
  if (!rows[0]) throw notFound('Godown not found');
  return rows[0];
}

/** SQL fragment: movements that belong to godown `g` (param index `p` holds g.id). */
const inGodown = (g, p) => (g.is_default ? `(godown_id IS NULL OR godown_id = $${p})` : `godown_id = $${p}`);

/** Map itemId -> stock held in that godown. */
async function godownStock(c, godown, itemIds) {
  if (!itemIds.length) return new Map();
  const { rows } = await c.query(
    `SELECT item_id, SUM(qty_in - qty_out) AS stock FROM stock_movements
      WHERE business_id = $1 AND item_id = ANY($2::bigint[]) AND ${inGodown(godown, 3)} GROUP BY item_id`,
    [godown.business_id, itemIds, godown.id]);
  return new Map(rows.map((r) => [r.item_id, Number(r.stock)]));
}

/** Throws a 409 when any item in `need` (Map itemId -> qty) would go below zero in this godown. */
async function assertGodownStock(c, godown, need, itemNames) {
  const have = await godownStock(c, godown, [...need.keys()]);
  for (const [itemId, qty] of need) {
    const h = have.get(itemId) || 0;
    if (h < qty) throw conflict(`Not enough stock for "${itemNames.get(itemId)}" in ${godown.name}: ${h} in stock, ${qty} needed`);
  }
}

async function list(c, businessId) {
  await ensureMainGodown(c, businessId);
  const { rows } = await c.query(
    `SELECT g.id, g.name, g.address, g.is_default, g.created_at,
            COALESCE((SELECT SUM(m.qty_in - m.qty_out) FROM stock_movements m
                       WHERE m.business_id = g.business_id
                         AND (m.godown_id = g.id OR (g.is_default AND m.godown_id IS NULL))), 0) AS stock_units
       FROM godowns g WHERE g.business_id = $1 AND g.is_active ORDER BY g.is_default DESC, g.name`, [businessId]);
  return rows;
}

async function create(c, { biz, userId, name, address }) {
  await ensureMainGodown(c, biz.id);
  try {
    const { rows } = await c.query('INSERT INTO godowns (business_id, name, address) VALUES ($1,$2,$3) RETURNING *', [biz.id, name, address || '']);
    await audit(c, { businessId: biz.id, userId, entity: 'godown', entityId: rows[0].id, action: 'create', details: { name } });
    return rows[0];
  } catch (e) {
    if (e.code === '23505') throw conflict(`A godown named "${name}" already exists`);
    throw e;
  }
}

async function update(c, { biz, userId, id, name, address }) {
  const g = await getGodown(c, biz.id, id);
  try {
    const { rows } = await c.query('UPDATE godowns SET name = COALESCE($3, name), address = COALESCE($4, address) WHERE id = $1 AND business_id = $2 RETURNING *',
      [g.id, biz.id, name ?? null, address ?? null]);
    await audit(c, { businessId: biz.id, userId, entity: 'godown', entityId: g.id, action: 'update' });
    return rows[0];
  } catch (e) {
    if (e.code === '23505') throw conflict(`A godown named "${name}" already exists`);
    throw e;
  }
}

/** A godown can only be removed when it holds no stock; the default godown can never be removed. */
async function remove(c, { biz, userId, id }) {
  const g = await getGodown(c, biz.id, id);
  if (g.is_default) throw badRequest('The Main Godown cannot be deleted');
  const { rows } = await c.query('SELECT COALESCE(SUM(qty_in - qty_out),0) AS s FROM stock_movements WHERE business_id = $1 AND godown_id = $2', [biz.id, g.id]);
  if (Number(rows[0].s) !== 0) throw conflict('This godown still holds stock. Transfer it to another godown first.');
  const { rows: used } = await c.query('SELECT 1 FROM invoices WHERE business_id = $1 AND godown_id = $2 LIMIT 1', [biz.id, g.id]);
  if (used[0]) {
    await c.query('UPDATE godowns SET is_active = FALSE WHERE id = $1', [g.id]);   // old invoices keep pointing at it
  } else {
    await c.query('DELETE FROM godowns WHERE id = $1', [g.id]);
  }
  await audit(c, { businessId: biz.id, userId, entity: 'godown', entityId: g.id, action: 'delete', details: { name: g.name } });
}

/** Per-godown stock of every stock-tracked item (for the stock-transfer screen). */
async function stockByGodown(c, businessId, { itemId } = {}) {
  await ensureMainGodown(c, businessId);
  const params = [businessId];
  let itemSql = '';
  if (itemId) { params.push(itemId); itemSql = 'AND i.id = $2'; }
  const { rows } = await c.query(
    `SELECT i.id AS item_id, i.name, i.unit, g.id AS godown_id, g.name AS godown_name,
            COALESCE(SUM(m.qty_in - m.qty_out), 0) AS qty
       FROM items i
       CROSS JOIN godowns g
       LEFT JOIN stock_movements m ON m.item_id = i.id AND m.business_id = i.business_id
            AND (m.godown_id = g.id OR (g.is_default AND m.godown_id IS NULL))
      WHERE i.business_id = $1 AND i.is_active AND i.stock_enabled AND g.business_id = i.business_id AND g.is_active ${itemSql}
      GROUP BY i.id, i.name, i.unit, g.id, g.name, g.is_default
     HAVING COALESCE(SUM(m.qty_in - m.qty_out), 0) <> 0 OR $${params.length + 1}::boolean
      ORDER BY i.name, g.is_default DESC, g.name`, [...params, !!itemId]);
  return rows;
}

/** Moves `qty` of an item from one godown to another: two ledger rows, total stock is unchanged. */
async function transfer(c, { biz, userId, fromId, toId, itemId, qty, note }) {
  if (String(fromId) === String(toId)) throw badRequest('Choose two different godowns');
  await ensureMainGodown(c, biz.id);
  const from = await getGodown(c, biz.id, fromId);
  const to = await getGodown(c, biz.id, toId);
  const { rows: it } = await c.query('SELECT * FROM items WHERE id = $1 AND business_id = $2 FOR UPDATE', [itemId, biz.id]);
  if (!it[0]) throw notFound('Item not found');
  if (!it[0].stock_enabled) throw badRequest(`"${it[0].name}" does not track stock`);
  if (!allowsNegativeStock(biz)) await assertGodownStock(c, from, new Map([[itemId, qty]]), new Map([[itemId, it[0].name]]));
  const text = note || `Transfer ${from.name} -> ${to.name}`;
  // ref_id points at the item (same convention as stock adjustments)
  await c.query(
    `INSERT INTO stock_movements (business_id, item_id, qty_out, reason, ref_type, ref_id, note, created_by, godown_id)
     VALUES ($1,$2,$3,'transfer_out','item',$2,$4,$5,$6)`, [biz.id, itemId, qty, text, userId, from.is_default ? null : from.id]);
  await c.query(
    `INSERT INTO stock_movements (business_id, item_id, qty_in, reason, ref_type, ref_id, note, created_by, godown_id)
     VALUES ($1,$2,$3,'transfer_in','item',$2,$4,$5,$6)`, [biz.id, itemId, qty, text, userId, to.is_default ? null : to.id]);
  await audit(c, { businessId: biz.id, userId, entity: 'item', entityId: itemId, action: 'stock_transfer',
    details: { from: from.name, to: to.name, qty } });
  return { item_id: itemId, from: from.name, to: to.name, qty };
}

module.exports = { ensureMainGodown, getGodown, godownStock, assertGodownStock, list, create, update, remove, stockByGodown, transfer };
