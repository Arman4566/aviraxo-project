# Galla Pro Billing Backend (Phase 1) v2

Node.js 22 + Express + PostgreSQL. The server is the **source of truth**: it numbers invoices, does the GST maths,
moves stock and keeps customer balances. The Flutter app only sends what the user typed.

## Run
```bash
npm install
createdb galla_pro
cp .env.example .env          # set DATABASE_URL, FIREBASE_PROJECT_ID=galla-pro-b61ef
npm run migrate               # applies db/schema.sql (safe to re-run)
npm start                     # http://localhost:4000
```
Postman/curl without Firebase: set `DEV_AUTH=true` and send `Authorization: Bearer dev:<any-uid>:<email>`
(never enable in production). In production the app sends its Firebase ID token, verified against Google's public keys.

## Tests
```bash
npm test                                  # unit tests (GST maths, Firebase token checks, helpers)
createdb aviraxo_it && psql aviraxo_it -f db/schema.sql
TEST_DB=aviraxo_it npm test               # + real PostgreSQL scenarios (sales, payments, stock, isolation, reports SQL)
```

## API (all under /api, JSON, money in integer paise)
| | |
|--|--|
| GET /me | user + business (null for a new account → app shows onboarding) |
| PUT /business | create/update business (name, GST, address, state, `settings` JSON) |
| GET/POST /items, GET/PUT/DELETE /items/:id | catalogue; stock is derived from a ledger |
| POST /items/:id/purchase-entry, /adjust; GET /items/:id/movements | stock in / corrections |
| GET/POST /parties, GET/PUT/DELETE /parties/:id, GET /parties/:id/ledger | customers & suppliers, live balance, statement |
| GET /invoices/next-number?doc_type= | preview of next number |
| POST /invoices | create (gstInvoice, retailInvoice, estimate, proforma, deliveryChallan) |
| GET /invoices, GET /invoices/:id, POST /invoices/:id/cancel | list (filters), detail with lines+payments, cancel |
| POST /payments, GET /payments | money received (explicit allocation or oldest-first) |
| GET /dashboard | home screen numbers in one call |
| GET /reports/sales, /receivables, /stock, /tax-summary, /parties | reports |

Errors: `{ "error": "human readable message" }` with 400/401/404/409/428. `428` = signed in but no business yet.

## Rules enforced on the server
Per-business isolation · gap-free numbering per series · stock can't go negative (unless the business allows it) ·
credit limit check · walk-in customers can't buy on credit · amount paid can never exceed the invoice ·
GST only for GST-registered businesses; CGST+SGST within the state, IGST across states · cancelling restores stock.

## Phase 2-6 additions

Run `npm run migrate` once: it now applies `db/schema.sql` and then `db/phase2.sql` (safe to re-run).

| Area | Endpoints |
|---|---|
| Payment tracking | `GET /api/receivables/summary`, `/aging`, `/parties`; `PUT /api/receivables/parties/:id/reminders` (pause/resume) |
| Reminders | `GET/POST/PUT/DELETE /api/reminders/rules`, `GET /api/reminders/due`, `POST /api/reminders/compose`, `POST/GET /api/reminders/log` |
| Promise to pay | `POST/GET /api/promises`, `PUT /api/promises/:id` |
| Expenses | `/api/expenses` (CRUD, recurring), `/categories`, `/summary` |
| Inventory | `GET /api/inventory/low-stock`, `GET /api/inventory/barcode/:code` |
| Documents | `POST /api/invoices/:id/convert` (estimate / proforma / challan to invoice) |
| Reports | `/api/reports/profit-loss`, `/day-book`, `/cash-flow`, `/cash-bank`, `/gstr1`, `/gstr3b` |
| Team | `/api/staff` (+ `/invite`, `/invites/:id`, `/:id`, `/audit/log`); roles owner, manager, cashier, accountant, viewer |
| Multi-firm | `X-Business-Id` header; `POST /api/business/new`; `GET /api/me` lists all firms |
| Backup | `GET /api/backup/export`, `POST /api/backup/restore` (owner, into an empty firm) |
| Insights | `/api/insights/summary`, `/forecast`, `/risk/:partyId`, `/check-invoice`, `/gstin/:gstin` |

Offline sync: `POST /api/invoices`, `/api/payments` and `/api/expenses` accept `client_ref`; sending the same one twice returns the original instead of creating a duplicate.

Reminders: the server works out who to chase and writes the message plus `wa.me`, `sms:`, `mailto:` and UPI links; the owner taps send. Fully automatic sending needs a WhatsApp Business API or SMS gateway account.

Tests: `TEST_DB=<db> PGHOST=... PGUSER=... npm test` (82 tests; database tests need PostgreSQL).


### Analytics
`GET /api/analytics/overview?from=YYYY-MM-DD&to=YYYY-MM-DD` (permission `reports.view`) returns totals, previous-period comparison, daily series, top items/customers, payment modes, expense categories, 6-month trend and weekday pattern. Cost/profit fields are hidden for roles without `items.see_cost`.

### AI (Google Gemini)
Set `GEMINI_API_KEY` (free key: https://aistudio.google.com/apikey) in the environment; `GEMINI_MODEL` defaults to `gemini-2.5-flash`, `AI_HOURLY_LIMIT` (default 40) caps calls per business per hour. With no key, AI endpoints answer 503 and everything else works.
All need `insights.view`:
- `GET /api/ai/status` - `{enabled}`
- `POST /api/ai/ask` `{question, history[]}` - answers from a fresh read-only snapshot of the business (sales, dues, stock). Roles without cost access never get profit numbers.
- `GET /api/ai/summary` - headline + 3-4 insight points with an action each.
- `POST /api/ai/reminder-draft` `{party_id, tone?, language, hint?}` - AI rewording of the payment reminder; amounts are checked and the plain template is returned if the AI fails or drops the amount.
- `POST /api/ai/scan-bill` `{image_base64, mime_type}` - items read from a bill photo (rates in paise). Needs `items.manage`.
Customer/item names are passed to the AI as data with an instruction not to follow text inside them. Data is sent to Google, so mention it in your privacy policy.


## Phase 7: Vyapar-style selling features (`npm run migrate` applies `db/phase4.sql`)

| Area | What it does |
|---|---|
| Sale line | `mrp`, `batch_no`, `mfg_date`, `exp_date`, `model_no`, `size`, `tax_inclusive` (rate typed "with tax"), `cess_rate` (% of taxable) and `additional_cess` (flat paise). Cess is added to the line total. |
| Sale header | `payment_terms` ("Net 30" sets the due date), `e_way_bill_no` (12 digits), `reverse_charge`, `godown_id`, `tcs_rate`, `tds_rate`. TCS is added to the total, TDS is deducted (see `src/utils/invoiceMath.js`). |
| Settings the server enforces | `settings.enableTcs` / `enableTds` (rates are refused when off), `compositeScheme` (no GST is charged), `eWayBill: false` / `reverseCharge: false` (refuse those fields), `godownManagement` (sales default to the Main Godown). |
| Godowns | `GET/POST /api/godowns`, `PUT/DELETE /api/godowns/:id`, `GET /api/godowns/stock?item_id=`, `POST /api/godowns/transfer`. Stock stays one ledger; `stock_movements.godown_id` NULL = Main Godown. A sale checks stock in the chosen godown; cancel and edit return it there. |
| Cash in hand | `GET /api/cash` (balance + transactions), `POST /api/cash/adjust` with `kind` add / reduce / cash_to_bank / bank_to_cash. The same adjustments feed `/api/reports/cash-bank` and `/cash-flow`. |
| Items | `mrp` (paise) on create / update / list. |

Tests: `test/vyapar_features.integration.test.js` (needs `TEST_DB`).
