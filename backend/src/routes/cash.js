const router = require('express').Router();
const { z } = require('zod');
const { query, withTransaction } = require('../db');
const validate = require('../middleware/validate');
const asyncHandler = require('../utils/asyncHandler');
const cash = require('../services/cash');

const isoDate = z.string().regex(/^\d{4}-\d{2}-\d{2}$/, 'Use YYYY-MM-DD');

// Current cash balance + the cash transactions behind it (newest first).
router.get('/', validate(z.object({ limit: z.coerce.number().int().min(1).max(1000).default(200) }), 'query'), asyncHandler(async (req, res) => {
  res.json(await cash.cashInHand({ query }, req.business, { limit: req.query.limit }));
}));

// "Adjust Cash" (add / reduce) and "Bank Transfer" (cash_to_bank / bank_to_cash).
router.post('/adjust', validate(z.object({
  kind: z.enum(['add', 'reduce', 'cash_to_bank', 'bank_to_cash']),
  amount: z.number().int().positive().max(1e12),                  // paise
  note: z.string().trim().max(200).default(''),
  entry_date: isoDate.optional(),
})), asyncHandler(async (req, res) => {
  const b = req.body;
  await withTransaction((c) => cash.adjustCash(c, { biz: req.business, userId: req.user.id, kind: b.kind, amount: b.amount, note: b.note, entryDate: b.entry_date }));
  res.status(201).json(await cash.cashInHand({ query }, req.business));
}));

module.exports = router;
