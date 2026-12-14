-- Purchase bills (stock received from a supplier). Safe to run repeatedly.
CREATE TABLE IF NOT EXISTS purchases (
  id               BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  business_id      UUID NOT NULL REFERENCES businesses(id) ON DELETE CASCADE,
  bill_no          TEXT NOT NULL,                 -- the supplier's own bill number
  bill_date        DATE NOT NULL,
  supplier_id      BIGINT REFERENCES parties(id),
  supplier_name    TEXT NOT NULL DEFAULT '',
  supplier_phone   TEXT NOT NULL DEFAULT '',
  supplier_gstin   TEXT NOT NULL DEFAULT '',
  gst_enabled      BOOLEAN NOT NULL DEFAULT FALSE,
  is_interstate    BOOLEAN NOT NULL DEFAULT FALSE,
  notes            TEXT NOT NULL DEFAULT '',
  subtotal         BIGINT NOT NULL,
  discount_total   BIGINT NOT NULL DEFAULT 0,
  taxable_value    BIGINT NOT NULL,
  cgst             BIGINT NOT NULL DEFAULT 0,
  sgst             BIGINT NOT NULL DEFAULT 0,
  igst             BIGINT NOT NULL DEFAULT 0,
  tax_total        BIGINT NOT NULL DEFAULT 0,
  grand_total      BIGINT NOT NULL,
  amount_paid      BIGINT NOT NULL DEFAULT 0,
  payment_status   TEXT NOT NULL DEFAULT 'unpaid' CHECK (payment_status IN ('unpaid','partial','paid')),
  status           TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active','cancelled')),
  cancel_reason    TEXT,
  created_by       UUID REFERENCES users(id),
  created_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (amount_paid >= 0 AND amount_paid <= grand_total)
);
-- The same supplier bill number cannot be entered twice (cancelled bills do not count).
CREATE UNIQUE INDEX IF NOT EXISTS purchases_bill_uq ON purchases (business_id, COALESCE(supplier_id, 0), lower(bill_no)) WHERE status = 'active';
CREATE INDEX IF NOT EXISTS purchases_biz_date ON purchases (business_id, bill_date);

CREATE TABLE IF NOT EXISTS purchase_lines (
  id                  BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  purchase_id         BIGINT NOT NULL REFERENCES purchases(id) ON DELETE CASCADE,
  item_id             BIGINT REFERENCES items(id),
  name                TEXT NOT NULL,
  unit                TEXT NOT NULL DEFAULT 'pcs',
  hsn                 TEXT NOT NULL DEFAULT '',
  gst_slab            NUMERIC(5,2) NOT NULL DEFAULT 0,
  qty                 NUMERIC(14,3) NOT NULL CHECK (qty > 0),   -- in the item's base unit (pieces)
  rate                BIGINT NOT NULL CHECK (rate >= 0),
  discount_is_percent BOOLEAN NOT NULL DEFAULT TRUE,
  discount_value      NUMERIC(14,3) NOT NULL DEFAULT 0,
  line_base           BIGINT NOT NULL,
  discount_amount     BIGINT NOT NULL DEFAULT 0,
  taxable_value       BIGINT NOT NULL,
  tax_amount          BIGINT NOT NULL DEFAULT 0,
  cgst                BIGINT NOT NULL DEFAULT 0,
  sgst                BIGINT NOT NULL DEFAULT 0,
  igst                BIGINT NOT NULL DEFAULT 0,
  line_total          BIGINT NOT NULL
);
CREATE INDEX IF NOT EXISTS purchase_lines_p ON purchase_lines (purchase_id);
