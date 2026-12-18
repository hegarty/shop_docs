# Cost intelligence — data model

Part of the [cost intelligence proposal](README.md). Status: accepted 2026-12-17 (ADR-0020). All tables live in
schema `product_portfolio`. Every table has `tenant_id` (ADR-0007). Existing tables are
unchanged unless noted.

**Conventions:**
- **Money:** `NUMERIC(20,6)` plus a `currency CHAR(3)` column beside every amount. Go
  uses `math/big.Rat`. Never floating point. Rounding happens only for display, and the
  stored value is exact.
- **Quantities:** `NUMERIC(14,4)`. **Unit conversions:** integer `numerator` /
  `denominator`, so "one side of a pair" is exactly 1/2.
- **Append-only:**
  - financial tables have no `UPDATE` or `DELETE` grants for the app role;
  - a status change is a new row in an `*_events` table, or a superseding row;
  - enforced by grants and by a migration test.
- **Missing is `NULL` with a reason, never `0`.** An explicit zero on a document (e.g.
  "shipping: 0.00") is stored as `0` with `presence = 'explicit'`.
- **Provenance:** every derived value references its inputs by ID plus a
  `method_version`.

## Entity-relationship diagram

```mermaid
erDiagram
  catalog_inventory_items ||--o{ catalog_variants : "sold as"
  catalog_variants ||--o{ catalog_price_history : "price over time"
  catalog_inventory_items ||--o{ catalog_shopify_cost_history : "Shopify unitCost over time"

  documents ||--o{ document_jobs : "processing attempts"
  documents ||--o{ document_extractions : "extraction runs"
  document_extractions ||--o{ extraction_values : "field values + evidence"
  documents ||--o| invoices : "approved as"
  invoices ||--o{ invoice_lines : contains
  invoices ||--o{ invoice_review_edits : "corrections (append-only)"
  invoices }o--|| suppliers : "issued by"

  suppliers ||--o{ supplier_aliases : "known as"
  suppliers ||--o{ supplier_item_relationships : supplies
  catalog_inventory_items ||--o{ supplier_item_relationships : "supplied by"
  supplier_item_relationships ||--o{ supplier_sku_mappings : "supplier part no. + unit conversion"

  invoice_lines ||--o| cost_records : "produces"
  cost_records }o--|| catalog_inventory_items : "cost of"
  cost_records }o--|| suppliers : from
  cost_records ||--o| cost_records : "supersedes"

  acquisition_expenses ||--o{ expense_allocations : "allocated by method"
  expense_allocations }o--|| invoice_lines : "to line"
  cost_records ||--o{ landed_cost_revisions : "landed over time"
  landed_cost_revisions }o--o{ expense_allocations : "includes"

  commercial_partners ||--o{ commercial_agreements : has
  commercial_agreements ||--o{ agreement_versions : "versioned terms"
  agreement_versions ||--o{ agreement_scope : "applies to items / rules"
  catalog_inventory_items ||--o{ item_commercial_classification : "classified (dated)"

  kit_bom_versions ||--o{ kit_bom_lines : components
  catalog_inventory_items ||--o{ kit_bom_versions : "kit composition over time"

  operating_expenses ||--o{ expense_attributions : "attributed by method"
```

## Schemas (DDL sketch)

### Price and Shopify-cost history (M3; written by the sync)

```sql
CREATE TABLE catalog_price_history (
  tenant_id TEXT NOT NULL, variant_id TEXT NOT NULL,
  price NUMERIC(20,6), compare_at_price NUMERIC(20,6), currency CHAR(3),
  first_observed_at TIMESTAMPTZ NOT NULL, last_confirmed_at TIMESTAMPTZ NOT NULL,
  PRIMARY KEY (tenant_id, variant_id, first_observed_at));
-- Change points only: an unchanged price advances last_confirmed_at (as inventory observations).

CREATE TABLE catalog_shopify_cost_history (
  tenant_id TEXT NOT NULL, inventory_item_id TEXT NOT NULL,
  unit_cost NUMERIC(20,6), currency CHAR(3),
  first_observed_at TIMESTAMPTZ NOT NULL, last_confirmed_at TIMESTAMPTZ NOT NULL,
  PRIMARY KEY (tenant_id, inventory_item_id, first_observed_at));
```

### Documents and extraction (M2)

```sql
CREATE TABLE documents (
  id BIGSERIAL PRIMARY KEY, tenant_id TEXT NOT NULL,
  sha256 CHAR(64) NOT NULL, s3_key TEXT NOT NULL, size_bytes BIGINT NOT NULL,
  media_type TEXT NOT NULL CHECK (media_type IN ('application/pdf','image/jpeg','image/png','image/webp')),  -- HEIC: converted client-side or refused
  original_filename TEXT NOT NULL, page_count INT,
  declared_type TEXT NOT NULL CHECK (declared_type IN ('invoice','proforma','credit_note','revised_invoice','freight_invoice','customs_entry','other')),
  uploaded_by TEXT NOT NULL, uploaded_at TIMESTAMPTZ NOT NULL,
  idempotency_key TEXT NOT NULL,
  UNIQUE (tenant_id, sha256),            -- byte-identical upload is the same document
  UNIQUE (tenant_id, idempotency_key));

CREATE TABLE document_jobs (
  id BIGSERIAL PRIMARY KEY, tenant_id TEXT NOT NULL, document_id BIGINT NOT NULL REFERENCES documents,
  status TEXT NOT NULL CHECK (status IN ('queued','running','succeeded','failed')),
  attempt INT NOT NULL, not_before TIMESTAMPTZ NOT NULL, error_code TEXT, error_detail TEXT,
  created_at TIMESTAMPTZ NOT NULL, finished_at TIMESTAMPTZ);
-- The only mutable table in this area (a work queue); its history is in audit_events.

CREATE TABLE document_extractions (
  id BIGSERIAL PRIMARY KEY, tenant_id TEXT NOT NULL, document_id BIGINT NOT NULL REFERENCES documents,
  model_id TEXT NOT NULL, model_platform TEXT NOT NULL,     -- e.g. bedrock
  prompt_version TEXT NOT NULL, schema_version TEXT NOT NULL,
  detected_type TEXT, raw_output JSONB NOT NULL,           -- schema-valid draft, untrusted
  input_tokens INT, output_tokens INT,
  checks JSONB NOT NULL,                                    -- deterministic check results
  created_at TIMESTAMPTZ NOT NULL);

CREATE TABLE extraction_values (
  id BIGSERIAL PRIMARY KEY, extraction_id BIGINT NOT NULL REFERENCES document_extractions,
  path TEXT NOT NULL,                     -- e.g. header.invoice_total, lines[7].line_total
  raw_text TEXT, normalized TEXT,
  presence TEXT NOT NULL CHECK (presence IN ('explicit','calculated','inferred','missing')),
  page INT, evidence_text TEXT, confidence TEXT CHECK (confidence IN ('high','medium','low')),
  validation TEXT NOT NULL CHECK (validation IN ('unchecked','passed','failed','corrected')));
```

### Invoices, review and approval (M2–M3)

```sql
CREATE TABLE invoices (               -- created at approval; one per approved document version
  id BIGSERIAL PRIMARY KEY, tenant_id TEXT NOT NULL,
  document_id BIGINT NOT NULL REFERENCES documents, extraction_id BIGINT NOT NULL REFERENCES document_extractions,
  supplier_id BIGINT NOT NULL REFERENCES suppliers,
  kind TEXT NOT NULL CHECK (kind IN ('invoice','proforma','credit_note','freight_invoice','customs_entry')),
  supplier_invoice_no TEXT, revision TEXT, invoice_date DATE, currency CHAR(3) NOT NULL,
  incoterm TEXT, purchase_order_ref TEXT, payment_terms TEXT,
  subtotal NUMERIC(20,6), invoice_total NUMERIC(20,6) NOT NULL,
  fx_rate NUMERIC(20,10), fx_rate_date DATE, fx_source TEXT,       -- required if currency <> shop currency
  is_final BOOLEAN NOT NULL,                                       -- proforma marked final (B2)
  supersedes_invoice_id BIGINT REFERENCES invoices,
  approved_by TEXT NOT NULL, approved_at TIMESTAMPTZ NOT NULL, method_version TEXT NOT NULL,
  UNIQUE (tenant_id, supplier_id, supplier_invoice_no, revision, kind));

CREATE TABLE invoice_lines (
  id BIGSERIAL PRIMARY KEY, invoice_id BIGINT NOT NULL REFERENCES invoices, line_no INT NOT NULL,
  disposition TEXT NOT NULL CHECK (disposition IN ('matched','unmatched','excluded','charge')),
  inventory_item_id TEXT,                               -- matched lines only
  supplier_part_no TEXT, devmoto_sku_printed TEXT, description TEXT, attributes JSONB,
  purchase_qty NUMERIC(14,4), purchase_uom TEXT,
  unit_price_printed NUMERIC(20,6), line_discount NUMERIC(20,6), line_total NUMERIC(20,6),
  conv_numerator INT, conv_denominator INT,             -- inventory units per purchase unit
  match_method TEXT, match_evidence JSONB, exclusion_reason TEXT,
  UNIQUE (invoice_id, line_no),
  CHECK ((disposition = 'matched') = (inventory_item_id IS NOT NULL)));

CREATE TABLE invoice_review_edits (   -- append-only draft edits before approval
  id BIGSERIAL PRIMARY KEY, tenant_id TEXT NOT NULL, document_id BIGINT NOT NULL REFERENCES documents,
  extraction_id BIGINT NOT NULL, path TEXT NOT NULL, old_value TEXT, new_value TEXT,
  reason TEXT NOT NULL, edited_by TEXT NOT NULL, edited_at TIMESTAMPTZ NOT NULL);
```

### Suppliers (extends the existing `suppliers` and `supplier_inventory_items`, M3)

```sql
ALTER TABLE suppliers ADD COLUMN legal_name TEXT, ADD COLUMN country CHAR(2),
  ADD COLUMN default_currency CHAR(3), ADD COLUMN payment_terms TEXT,
  ADD COLUMN status TEXT NOT NULL DEFAULT 'active';     -- expand-only; existing rows valid

CREATE TABLE supplier_aliases (
  tenant_id TEXT NOT NULL, supplier_id BIGINT NOT NULL REFERENCES suppliers,
  alias TEXT NOT NULL, alias_key TEXT NOT NULL,         -- normalised: case, punctuation, "Co., Ltd." forms
  source_document_id BIGINT REFERENCES documents, created_by TEXT NOT NULL, created_at TIMESTAMPTZ NOT NULL,
  PRIMARY KEY (tenant_id, alias_key));                  -- one alias → one supplier

CREATE TABLE supplier_item_relationships (            -- effective-dated; never overwritten
  id BIGSERIAL PRIMARY KEY, tenant_id TEXT NOT NULL,
  supplier_id BIGINT NOT NULL REFERENCES suppliers, inventory_item_id TEXT NOT NULL,
  preferred BOOLEAN NOT NULL, moq NUMERIC(14,4), pack_size NUMERIC(14,4), lead_time_days INT,
  effective_from DATE NOT NULL, effective_to DATE,      -- NULL = open
  status TEXT NOT NULL CHECK (status IN ('active','ended')),
  source_invoice_id BIGINT REFERENCES invoices, supersedes_id BIGINT REFERENCES supplier_item_relationships,
  created_by TEXT NOT NULL, created_at TIMESTAMPTZ NOT NULL,
  EXCLUDE USING gist (tenant_id WITH =, inventory_item_id WITH =,
    daterange(effective_from, effective_to) WITH &&) WHERE (preferred));  -- one preferred at a time

CREATE TABLE supplier_sku_mappings (                  -- reused on later invoices
  id BIGSERIAL PRIMARY KEY, tenant_id TEXT NOT NULL, supplier_id BIGINT NOT NULL REFERENCES suppliers,
  supplier_part_no TEXT, description_key TEXT,          -- at least one
  variant_signature JSONB,                              -- e.g. {"color":"silver"} distinguishing variants
  inventory_item_id TEXT NOT NULL, conv_numerator INT NOT NULL, conv_denominator INT NOT NULL,
  approved_from_invoice_line_id BIGINT NOT NULL REFERENCES invoice_lines,
  valid_from DATE NOT NULL, retired_at TIMESTAMPTZ);
```

The existing `supplier_inventory_items` stays and is migrated into
`supplier_item_relationships` as open, non-preferred relationships from their creation
date. Workflow 2 keeps working.

### Cost records (M3) and landed cost (M4)

```sql
CREATE TABLE cost_records (
  id BIGSERIAL PRIMARY KEY, tenant_id TEXT NOT NULL,
  inventory_item_id TEXT NOT NULL, supplier_id BIGINT NOT NULL REFERENCES suppliers,
  invoice_id BIGINT NOT NULL REFERENCES invoices, invoice_line_id BIGINT NOT NULL REFERENCES invoice_lines,
  effective_date DATE NOT NULL,          -- business date (B1)
  recorded_at TIMESTAMPTZ NOT NULL,      -- when the system learned it (extraction time)
  approved_at TIMESTAMPTZ NOT NULL, approved_by TEXT NOT NULL,
  currency CHAR(3) NOT NULL, fx_rate NUMERIC(20,10), fx_rate_date DATE, fx_source TEXT,
  purchase_qty NUMERIC(14,4) NOT NULL, inventory_qty NUMERIC(14,4) NOT NULL,
  purchase_line_total NUMERIC(20,6) NOT NULL,
  purchase_unit_cost NUMERIC(20,6) NOT NULL,    -- line_total ÷ inventory_qty, in shop currency
  status TEXT NOT NULL CHECK (status IN ('approved','provisional')),
  method_version TEXT NOT NULL,
  kind TEXT NOT NULL CHECK (kind IN ('purchase','correction','credit')),
  supersedes_id BIGINT REFERENCES cost_records,  -- correction or revised invoice; never an UPDATE
  UNIQUE (invoice_line_id, kind, supersedes_id));
-- "Current" = newest approved row per (item, supplier, invoice_line) not superseded.

CREATE TABLE acquisition_expenses (
  id BIGSERIAL PRIMARY KEY, tenant_id TEXT NOT NULL,
  kind TEXT NOT NULL CHECK (kind IN ('intl_freight','domestic_freight','duty','brokerage','import_other','discount','other')),
  amount NUMERIC(20,6) NOT NULL, currency CHAR(3) NOT NULL, fx_rate NUMERIC(20,10),
  source_invoice_id BIGINT REFERENCES invoices, source_line_no INT,   -- one source line → one expense
  shipment_ref TEXT, applies_to_invoice_ids BIGINT[] NOT NULL,
  allocation_method TEXT NOT NULL CHECK (allocation_method IN ('line_value','quantity','weight','volume','manual')),
  status TEXT NOT NULL CHECK (status IN ('provisional','final')),
  supersedes_id BIGINT REFERENCES acquisition_expenses,
  created_by TEXT NOT NULL, created_at TIMESTAMPTZ NOT NULL,
  UNIQUE (tenant_id, source_invoice_id, source_line_no));            -- no double counting

CREATE TABLE expense_allocations (
  expense_id BIGINT NOT NULL REFERENCES acquisition_expenses, invoice_line_id BIGINT NOT NULL REFERENCES invoice_lines,
  basis_value NUMERIC(20,6) NOT NULL, allocated_amount NUMERIC(20,6) NOT NULL,
  PRIMARY KEY (expense_id, invoice_line_id));
-- Invariant (checked in the approving transaction): Σ allocated_amount = expense amount exactly
-- (remainder cents assigned deterministically: largest basis first, then line_no).

CREATE TABLE landed_cost_revisions (
  id BIGSERIAL PRIMARY KEY, cost_record_id BIGINT NOT NULL REFERENCES cost_records,
  revision INT NOT NULL, landed_unit_cost NUMERIC(20,6) NOT NULL,
  components JSONB NOT NULL,   -- {expense_id: per-unit amount}, so every figure is traceable
  completeness TEXT NOT NULL CHECK (completeness IN ('provisional','final')),
  missing_components TEXT[] NOT NULL,   -- e.g. {'duty'}: shown, never assumed zero
  method_version TEXT NOT NULL, created_at TIMESTAMPTZ NOT NULL,
  UNIQUE (cost_record_id, revision));
```

### Kits (M4)

```sql
CREATE TABLE kit_bom_versions (
  id BIGSERIAL PRIMARY KEY, tenant_id TEXT NOT NULL, kit_inventory_item_id TEXT NOT NULL,
  source TEXT NOT NULL CHECK (source IN ('provider_feed','operator')),
  effective_from DATE NOT NULL, effective_to DATE, approved_by TEXT, approved_at TIMESTAMPTZ);
CREATE TABLE kit_bom_lines (
  bom_version_id BIGINT NOT NULL REFERENCES kit_bom_versions, component_inventory_item_id TEXT NOT NULL,
  quantity NUMERIC(14,4) NOT NULL CHECK (quantity > 0), packaging BOOLEAN NOT NULL DEFAULT false,
  PRIMARY KEY (bom_version_id, component_inventory_item_id));
```

The existing `kit_components` stays as the current-state projection from a feed.

### Commercial agreements (M5) — see [commercial-agreements.md](commercial-agreements.md)

```sql
CREATE TABLE commercial_partners (id BIGSERIAL PRIMARY KEY, tenant_id TEXT NOT NULL, name TEXT NOT NULL,
  supplier_id BIGINT REFERENCES suppliers, UNIQUE (tenant_id, name));
CREATE TABLE commercial_agreements (id BIGSERIAL PRIMARY KEY, tenant_id TEXT NOT NULL,
  partner_id BIGINT NOT NULL REFERENCES commercial_partners, classification TEXT NOT NULL,
  title TEXT NOT NULL, created_by TEXT NOT NULL, created_at TIMESTAMPTZ NOT NULL);
CREATE TABLE agreement_versions (
  id BIGSERIAL PRIMARY KEY, agreement_id BIGINT NOT NULL REFERENCES commercial_agreements,
  version INT NOT NULL, effective_from DATE NOT NULL, effective_to DATE,
  model TEXT NOT NULL CHECK (model IN ('pending','consignment','fulfilment_only','revenue_share',
         'fixed_remittance','per_unit_fee','commission','wholesale','hybrid')),
  inventory_owner TEXT NOT NULL CHECK (inventory_owner IN ('devmoto','partner','unknown')),
  terms JSONB NOT NULL,                  -- typed per model, validated by the app
  expense_responsibility JSONB NOT NULL, -- {freight_in: partner|devmoto|split|unknown, ...}
  settlement JSONB NOT NULL, supporting_document_ids BIGINT[] NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('draft','approved','superseded')),
  retroactive_amendment_of BIGINT REFERENCES agreement_versions,  -- explicit, audited
  approved_by TEXT, approved_at TIMESTAMPTZ,
  UNIQUE (agreement_id, version));
CREATE TABLE agreement_scope (
  agreement_version_id BIGINT NOT NULL REFERENCES agreement_versions,
  rule TEXT NOT NULL CHECK (rule IN ('sku_prefix','inventory_item')), value TEXT NOT NULL,
  PRIMARY KEY (agreement_version_id, rule, value));
CREATE TABLE item_commercial_classification (   -- resolved per item and date, recomputed on change
  tenant_id TEXT NOT NULL, inventory_item_id TEXT NOT NULL, effective_from DATE NOT NULL,
  agreement_version_id BIGINT REFERENCES agreement_versions, classification TEXT NOT NULL,
  resolved_by TEXT NOT NULL,                       -- 'rule:sku_prefix:MXW-' or 'explicit'
  PRIMARY KEY (tenant_id, inventory_item_id, effective_from));
```

### Operating and marketing expenses (M6)

```sql
CREATE TABLE operating_expenses (
  id BIGSERIAL PRIMARY KEY, tenant_id TEXT NOT NULL,
  category TEXT NOT NULL CHECK (category IN ('ads_google','ads_meta','ads_shop','affiliate','payment_fees',
    'fulfilment_3pl','pick_pack','packaging','outbound_shipping','returns','chargebacks','other')),
  amount NUMERIC(20,6) NOT NULL, currency CHAR(3) NOT NULL,
  period_start DATE NOT NULL, period_end DATE NOT NULL, campaign_ref TEXT,
  source TEXT NOT NULL, source_import_id BIGINT, external_id TEXT,     -- de-dupe on (source, external_id)
  created_by TEXT NOT NULL, created_at TIMESTAMPTZ NOT NULL, supersedes_id BIGINT REFERENCES operating_expenses,
  UNIQUE (tenant_id, source, external_id));
CREATE TABLE expense_attributions (
  expense_id BIGINT NOT NULL REFERENCES operating_expenses, revision INT NOT NULL,
  method TEXT NOT NULL CHECK (method IN ('direct','by_revenue','by_units','manual','unallocated')),
  target_kind TEXT CHECK (target_kind IN ('inventory_item','variant','product','collection','campaign')),
  target_id TEXT, amount NUMERIC(20,6) NOT NULL, method_version TEXT NOT NULL,
  PRIMARY KEY (expense_id, revision, method, target_kind, target_id));
-- Σ per revision = expense amount; any remainder is an explicit 'unallocated' row.
```

## Identifier rules
- **Inventory item GID** is the join key for every cost, relationship, BOM line and
  classification. Variant GIDs are used for prices; SKUs are only *matching evidence*.
- **SKUs are never rewritten.** A printed DevMoto SKU is compared case-insensitively with
  every SKU any item has *ever* carried (`catalog_sku_history`, as reservations do).
  The result is evidence, not a decision.
- **The ADR-0016 handover** (catalog from the ingestor) keeps the same GIDs, so no
  financial table changes.
