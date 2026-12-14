const router = require('express').Router();
const { z } = require('zod');
const { query, withTransaction } = require('../db');
const validate = require('../middleware/validate');
const asyncHandler = require('../utils/asyncHandler');
const { parseId } = require('../utils/ids');
const { forbidden } = require('../utils/errors');
const { can } = require('../utils/permissions');
const svc = require('../services/purchases');

const isoDate = z.string().regex(/^\d{4}-\d{2}-\d{2}$/, 'Use YYYY-MM-DD').refine((s) => !Number.isNaN(Date.parse(`${s}T00:00:00Z`)), 'Not a real date');
const lineSchema = z.object({
  item_id: z.number().int().positive().nullable().optional(),
  name: z.string().trim().min(1).max(300),
  unit: z.string().trim().max(20).default('pcs'),
  hsn: z.string().trim().max(10).default(''),
  gst_slab: z.number().min(0).max(100).default(0),
  qty: z.number().positive().max(1e7),                       // pieces
  rate: z.number().int().min(0),                              // paise per piece
  discount_is_percent: z.boolean().default(true),
  discount_value: z.number().min(0).default(0),
  tax_inclusive: z.boolean().default(false),
});
const base = z.object({
  bill_no: z.string().trim().min(1, 'Enter the supplier bill number').max(60),
  bill_date: isoDate.optional(),
  supplier_id: z.number().int().positive().nullable().optional(),
  supplier_name: z.string().trim().max(200).default(''),
  gst_enabled: z.boolean().default(false),
  amount_paid: z.number().int().min(0).optional(),
  notes: z.string().max(1000).default(''),
  update_prices: z.boolean().optional(),
  lines: z.array(lineSchema).min(1, 'Add at least one item').max(200),
});
const need = (perm, msg) => (req, _res, next) => (can(req.business.role, perm) ? next() : next(forbidden(msg)));

router.use(need('items.see_cost', 'Your role cannot see purchases'));

router.get('/', validate(z.object({
  supplier_id: z.coerce.number().int().positive().optional(), from: isoDate.optional(), to: isoDate.optional(),
  status: z.enum(['active', 'cancelled', 'all']).default('active'),
  limit: z.coerce.number().int().min(1).max(500).default(200), offset: z.coerce.number().int().min(0).default(0),
}), 'query'), asyncHandler(async (req, res) => {
  res.json(await svc.listPurchases({ query }, req.business.id, req.query));
}));

router.get('/:id', asyncHandler(async (req, res) => {
  res.json({ purchase: await svc.loadPurchase({ query }, req.business.id, parseId(req.params.id)) });
}));

router.post('/', need('items.manage', 'Your role cannot add purchases'), validate(base), asyncHandler(async (req, res) => {
  const id = await withTransaction((c) => svc.createPurchase(c, { biz: req.business, userId: req.user.id, body: req.body }));
  res.status(201).json({ purchase: await svc.loadPurchase({ query }, req.business.id, id) });
}));

router.put('/:id', need('items.manage', 'Your role cannot edit purchases'), validate(base), asyncHandler(async (req, res) => {
  const id = parseId(req.params.id);
  await withTransaction((c) => svc.updatePurchase(c, { biz: req.business, userId: req.user.id, id, body: req.body }));
  res.json({ purchase: await svc.loadPurchase({ query }, req.business.id, id) });
}));

router.post('/:id/payment', need('items.manage', 'Your role cannot record supplier payments'), validate(z.object({ amount: z.number().int().positive() })), asyncHandler(async (req, res) => {
  const id = parseId(req.params.id);
  await withTransaction((c) => svc.payPurchase(c, { biz: req.business, userId: req.user.id, id, amount: req.body.amount }));
  res.json({ purchase: await svc.loadPurchase({ query }, req.business.id, id) });
}));

router.post('/:id/cancel', need('items.manage', 'Your role cannot cancel purchases'), validate(z.object({ reason: z.string().trim().min(3).max(300) })), asyncHandler(async (req, res) => {
  const id = parseId(req.params.id);
  await withTransaction((c) => svc.cancelPurchase(c, { biz: req.business, userId: req.user.id, id, reason: req.body.reason }));
  res.json({ purchase: await svc.loadPurchase({ query }, req.business.id, id) });
}));

module.exports = router;
