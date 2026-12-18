-- Vyapar-style selling features: batch / MRP / cess on lines, godowns + stock transfer, E-Way bill, TCS / TDS, cash adjustments.
-- Safe to re-run: every statement is idempotent. Applied after phase3.sql by `npm run migrate`.

-- ---------- Godowns (stock locations) ----------
CREATE TABLE IF NOT EXISTS godowns (
  id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  business_id UUID NOT NULL REFERENCES businesses(id) ON DELETE CASCADE,
  name        TEXT NOT NULL,
  address     TEXT NOT NULL DEFAULT '',
  is_default  BOOLEAN NOT NULL DEFAULT FALSE,   -- the "Main Godown": stock rows with no godown_id belong to it
  is_active   BOOLEAN NOT NULL DEFAULT TRUE,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS godowns_name_uq ON godowns (business_id, lower(name)) WHERE is_active;
CREATE UNIQUE INDEX IF NOT EXISTS godowns_one_default ON godowns (business_id) WHERE is_default;

ALTER TABLE stock_movements ADD COLUMN IF NOT EXISTS godown_id BIGINT REFERENCES godowns(id);
CREATE INDEX IF NOT EXISTS stock_mov_godown ON stock_movements (business_id, godown_id);

-- ---------- Items ----------
ALTER TABLE items ADD COLUMN IF NOT EXISTS mrp BIGINT NOT NULL DEFAULT 0 CHECK (mrp >= 0);

-- ---------- Invoice header ----------
ALTER TABLE invoices ADD COLUMN IF NOT EXISTS godown_id      BIGINT REFERENCES godowns(id);
ALTER TABLE invoices ADD COLUMN IF NOT EXISTS payment_terms  TEXT    NOT NULL DEFAULT '';     -- 'Net 30', 'Immediate' ...
ALTER TABLE invoices ADD COLUMN IF NOT EXISTS e_way_bill_no  TEXT    NOT NULL DEFAULT '';
ALTER TABLE invoices ADD COLUMN IF NOT EXISTS reverse_charge BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE invoices ADD COLUMN IF NOT EXISTS cess_total     BIGINT  NOT NULL DEFAULT 0;
ALTER TABLE invoices ADD COLUMN IF NOT EXISTS tcs_rate       NUMERIC(5,2) NOT NULL DEFAULT 0;
ALTER TABLE invoices ADD COLUMN IF NOT EXISTS tcs_amount     BIGINT  NOT NULL DEFAULT 0;
ALTER TABLE invoices ADD COLUMN IF NOT EXISTS tds_rate       NUMERIC(5,2) NOT NULL DEFAULT 0;
ALTER TABLE invoices ADD COLUMN IF NOT EXISTS tds_amount     BIGINT  NOT NULL DEFAULT 0;

-- ---------- Invoice lines ----------
ALTER TABLE invoice_lines ADD COLUMN IF NOT EXISTS tax_inclusive  BOOLEAN NOT NULL DEFAULT FALSE;  -- rate was entered "with tax"
ALTER TABLE invoice_lines ADD COLUMN IF NOT EXISTS mrp            BIGINT  NOT NULL DEFAULT 0;
ALTER TABLE invoice_lines ADD COLUMN IF NOT EXISTS batch_no       TEXT    NOT NULL DEFAULT '';
ALTER TABLE invoice_lines ADD COLUMN IF NOT EXISTS mfg_date       DATE;
ALTER TABLE invoice_lines ADD COLUMN IF NOT EXISTS exp_date       DATE;
ALTER TABLE invoice_lines ADD COLUMN IF NOT EXISTS model_no       TEXT    NOT NULL DEFAULT '';
ALTER TABLE invoice_lines ADD COLUMN IF NOT EXISTS size           TEXT    NOT NULL DEFAULT '';
ALTER TABLE invoice_lines ADD COLUMN IF NOT EXISTS cess_rate      NUMERIC(5,2) NOT NULL DEFAULT 0;   -- % of taxable value
ALTER TABLE invoice_lines ADD COLUMN IF NOT EXISTS additional_cess BIGINT NOT NULL DEFAULT 0;         -- flat paise typed on the line
ALTER TABLE invoice_lines ADD COLUMN IF NOT EXISTS cess_amount    BIGINT  NOT NULL DEFAULT 0;         -- computed: rate part + flat part

-- ---------- Cash in hand: manual adjustments and cash <-> bank transfers ----------
CREATE TABLE IF NOT EXISTS cash_adjustments (
  id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  business_id UUID NOT NULL REFERENCES businesses(id) ON DELETE CASCADE,
  entry_date  DATE NOT NULL,
  kind        TEXT NOT NULL CHECK (kind IN ('add','reduce','cash_to_bank','bank_to_cash')),
  amount      BIGINT NOT NULL CHECK (amount > 0),
  note        TEXT NOT NULL DEFAULT '',
  created_by  UUID REFERENCES users(id),
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS cash_adj_biz ON cash_adjustments (business_id, entry_date DESC);
