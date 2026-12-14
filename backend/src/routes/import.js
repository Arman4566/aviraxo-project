const router = require('express').Router();
const { z } = require('zod');
const { query, withTransaction } = require('../db');
const validate = require('../middleware/validate');
const asyncHandler = require('../utils/asyncHandler');
const { forbidden } = require('../utils/errors');
const { can } = require('../utils/permissions');
const importer = require('../services/importer');
const { audit } = require('../utils/audit');
const fullExport = require('../services/fullExport');

const typeEnum = z.enum(['items', 'parties']);
const allow = (req, type) => {
  const perm = type === 'items' ? 'items.manage' : 'parties.manage';
  if (!can(req.business.role, perm)) throw forbidden(`Your role cannot import ${type}`);
};

// Blank template (.xlsx) with the right headers, one example row and instructions.
router.get('/template', validate(z.object({ type: typeEnum }), 'query'), (req, res) => {
  allow(req, req.query.type);
  res.setHeader('Content-Type', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
  res.setHeader('Content-Disposition', `attachment; filename="aviraxo-${req.query.type}-template.xlsx"`);
  res.send(importer.templateFile(req.query.type));
});

const fileBody = z.object({
  type: typeEnum,
  file_base64: z.string().min(20).max(7_000_000),
  file_name: z.string().trim().min(1).max(200),
  mode: z.enum(['skip', 'update']).default('skip'),
});
const clean = (b) => ({ fileBase64: b.file_base64.replace(/^data:[^,]+,/, ''), fileName: b.file_name });

// Nothing is written: returns each row's status (ok / exists / duplicate / error) and the reasons.
router.post('/preview', validate(fileBody), asyncHandler(async (req, res) => {
  allow(req, req.body.type);
  res.json(await importer.preview({ query }, req.business, req.body.type, clean(req.body)));
}));

// Writes the valid rows in one transaction; invalid rows are returned with their reason, never dropped silently.
router.post('/commit', validate(fileBody), asyncHandler(async (req, res) => {
  allow(req, req.body.type);
  res.json(await withTransaction((c) => importer.commit(c, { biz: req.business, userId: req.user.id, type: req.body.type, file: clean(req.body), mode: req.body.mode })));
}));

// Everything in the business as one Excel workbook (Items and Parties sheets can be imported back).
router.get('/export-all', asyncHandler(async (req, res) => {
  if (!can(req.business.role, 'items.see_cost') || !can(req.business.role, 'parties.view')) {
    throw forbidden('Exporting all data is only available to the owner, manager and accountant');
  }
  const { file } = await fullExport.build({ query }, req.business);
  await audit({ query }, { businessId: req.business.id, userId: req.user.id, entity: 'business', action: 'export_all' }).catch(() => {});
  res.setHeader('Content-Type', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
  res.setHeader('Content-Disposition', `attachment; filename="aviraxo-all-data-${new Date().toISOString().slice(0, 10)}.xlsx"`);
  res.send(file);
}));

const anyBody = fileBody.omit({ type: true });
const guardAll = (req) => {
  if (!can(req.business.role, 'items.manage') || !can(req.business.role, 'parties.manage')) throw forbidden('Your role cannot import data');
};
router.post('/preview-all', validate(anyBody), asyncHandler(async (req, res) => {
  guardAll(req);
  res.json(await importer.previewAll({ query }, req.business, clean(req.body)));
}));
router.post('/commit-all', validate(anyBody), asyncHandler(async (req, res) => {
  guardAll(req);
  res.json(await withTransaction((c) => importer.commitAll(c, { biz: req.business, userId: req.user.id, file: clean(req.body), mode: req.body.mode })));
}));

module.exports = router;
