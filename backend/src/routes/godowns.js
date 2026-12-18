const router = require('express').Router();
const { z } = require('zod');
const { query, withTransaction } = require('../db');
const validate = require('../middleware/validate');
const asyncHandler = require('../utils/asyncHandler');
const { parseId } = require('../utils/ids');
const g = require('../services/godowns');

const body = z.object({ name: z.string().trim().min(1).max(80), address: z.string().trim().max(300).default('') });

router.get('/', asyncHandler(async (req, res) => {
  const godowns = await withTransaction((c) => g.list(c, req.business.id));   // may create the Main Godown on first use
  res.json({ godowns });
}));

router.post('/', validate(body), asyncHandler(async (req, res) => {
  const godown = await withTransaction((c) => g.create(c, { biz: req.business, userId: req.user.id, ...req.body }));
  res.status(201).json({ godown });
}));

// Stock of each item in each godown (non-zero rows, or one item's rows with ?item_id=).
router.get('/stock', asyncHandler(async (req, res) => {
  const itemId = req.query.item_id ? parseId(req.query.item_id) : undefined;
  res.json({ stock: await withTransaction((c) => g.stockByGodown(c, req.business.id, { itemId })) });
}));

router.post('/transfer', validate(z.object({
  from_godown_id: z.number().int().positive(), to_godown_id: z.number().int().positive(),
  item_id: z.number().int().positive(), qty: z.number().positive().max(1e7), note: z.string().trim().max(200).default(''),
})), asyncHandler(async (req, res) => {
  const b = req.body;
  const transfer = await withTransaction((c) => g.transfer(c, { biz: req.business, userId: req.user.id,
    fromId: b.from_godown_id, toId: b.to_godown_id, itemId: b.item_id, qty: b.qty, note: b.note }));
  res.status(201).json({ transfer });
}));

router.put('/:id', validate(body.partial()), asyncHandler(async (req, res) => {
  const godown = await withTransaction((c) => g.update(c, { biz: req.business, userId: req.user.id, id: parseId(req.params.id), ...req.body }));
  res.json({ godown });
}));

router.delete('/:id', asyncHandler(async (req, res) => {
  await withTransaction((c) => g.remove(c, { biz: req.business, userId: req.user.id, id: parseId(req.params.id) }));
  res.json({ ok: true });
}));

module.exports = router;
