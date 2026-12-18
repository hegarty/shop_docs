# Cost intelligence — roadmap and testing

Part of the [cost intelligence proposal](README.md). Status: accepted 2026-12-17 (ADR-0020). Each milestone
ships independently: its own Product Portfolio ADR amendment, route-surface test changes,
acceptance-matrix rows, `make verify`, and an owner-merged promotion. Infrastructure is
prepared as PRs and applied by the owner.

**Priority:** M2 and M3 together deliver the immediate goal: approved invoice costs and
supplier relationships in the catalog.

## M1 — Discovery and architecture (this proposal)
- **Objective:** agree the boundary, data model and methods before code.
- **Scope:** this document set; ADR-0020.
- **Dependencies:** none.
- **Tasks:** owner review; answer B1–B16; accept or amend ADR-0020.
- **Acceptance:** ADR-0020 accepted; decisions B5, B10, B14, B16 (needed for M2) recorded.
- **Risks:** scope creep across milestones.
- **Decisions:** all of README §3, at minimum the M2 ones.

## M2 — Invoice ingestion and extraction
- **Objective:** documents uploaded, stored durably, extracted into reviewable drafts.
- **Scope:**
  - upload, duplicate-by-hash, S3 storage, the job queue, the worker;
  - Bedrock extraction with the v1 schema, deterministic checks;
  - review screen (read-only plus draft edits);
  - retry and manual entry;
  - new roles.
- **Dependencies:**
  - S3 bucket, IAM and Bedrock model access (Infrastructure Agent; owner applies);
  - retain entry (Lifecycle);
  - roles and groups (`shop_keycloak`);
  - B5, B10, B14, B16 (decided 2026-12-17).
- **Tasks:**
  1. Product Portfolio ADR 0009 (write surface: `POST /documents`, retry, draft edits)
     and `AllowedOperatorWrites`.
  2. Migration 0004 (documents, jobs, extractions, values, review edits).
  3. `internal/documents` (sniff, hash, S3 behind an interface with an in-memory fake).
  4. `internal/extraction`:
     - a Claude client behind an interface, with a recorded-response fake for tests;
     - schema v1, prompt v1, the checks.
  5. `cmd/extract` worker (claim, retry, backoff, failure codes).
  6. Review UI; presigned download.
  7. **Model evaluation on synthetic fixtures**: Claude Opus 5.5 at medium effort is the
     baseline. A cheaper model or lower effort is adopted only if field-level accuracy
     holds on the fixture set, and the owner decides.
  8. Log-redaction test.
- **Acceptance:**
  - PDF, scanned-image PDF, multi-page and image uploads extract into drafts (fixtures);
  - byte-identical re-upload returns the same document;
  - failed extraction retries then shows as failed, with retry and manual entry working;
  - checks flag the rounded-price, invoice-level-charge and total cases correctly;
  - no financial record can be created in M2;
  - logs carry no document content;
  - `make verify` passes.
- **Risks:** model output drift (pinned model ID, schema validation, fixtures); Bedrock
  quota and enablement.
- **Decisions:** B5, B10, B14, B16 (decided 2026-12-17).

## M3 — Supplier and cost intelligence
- **Objective:** approve invoices into cost records and supplier relationships, and
  show them in the catalog.
- **Scope:**
  - matching ladder;
  - unit conversions;
  - supplier aliases and relationships (effective-dated);
  - supplier SKU mappings;
  - approval (all checks re-run inside the transaction);
  - cost records and corrections;
  - price and Shopify-cost history in the sync;
  - catalog cost precedence;
  - Financials tab;
  - `v_approved_unit_costs`.
- **Dependencies:** M2; B1–B4, B6, B9, B12.
- **Tasks:**
  1. ADR amendment (approve/reject, correct, supplier aliases and relationships).
  2. Migration 0005 (invoices, lines, suppliers extension, aliases, relationships,
     mappings, cost records, price history); backfill `supplier_inventory_items` →
     relationships.
  3. `internal/matching`, `internal/costs`, `economics` precedence.
  4. UI.
  5. Grants and the append-only migration test.
- **Acceptance:**
  - exact SKU match suggested, and a contradicted one blocks;
  - ambiguous matches never auto-approve;
  - a pack, set or per-side conversion produces the right unit cost;
  - approval is idempotent; reprocessing creates no duplicates;
  - a revised invoice supersedes, and a correction keeps the original;
  - a supplier switch keeps the previous relationship;
  - an alias resolves to the existing supplier;
  - the catalog shows cost, source, date, basis and status, with every figure
    drill-downable;
  - `viewer` no longer sees costs;
  - `make verify` passes.
- **Risks:** reviewer load on first invoices (mappings make later ones fast); unit
  ambiguity.
- **Decisions:** B1–B4, B6, B9, B12.

## M4 — Landed cost and kit economics
- **Objective:** allocate freight, duty and adjustments into landed costs; cost kits.
- **Scope:**
  - acquisition expenses (from invoice charges and separate freight or customs
    documents);
  - allocation methods;
  - landed revisions (provisional/final);
  - versioned kit BOMs;
  - kit cost;
  - estimated gross profit and margin on the landed basis;
  - optional evidence verification against the PDF text layer.
- **Dependencies:** M3; B7, B8, B11, B15.
- **Acceptance:**
  - freight allocation sums exactly, for every method;
  - late freight creates a revision without touching the purchase;
  - a DDP item is final with an "included" reason;
  - unknown freight is provisional, never zero;
  - double counting is flagged;
  - kit cost = Σ qty × component cost, and is incomplete with any component missing;
  - historical BOM versions apply by date;
  - historical prices are used for as-of margins.
- **Risks:** missing weights; BOM source.
- **Decisions:** B7, B8, B11, B15.

## M5 — Commercial agreements
- **Objective:** classify items by agreement and handle MXW explicitly.
- **Scope:**
  - partners, agreements, versions, scope rules, dated classification;
  - "pending" display;
  - mixed-ownership kits;
  - agreement approval workflow.
- **Dependencies:** M3 (M4 for kits); B13 for anything beyond "pending".
- **Acceptance:**
  - `MXW-` items show "Commercial terms pending — profitability unavailable";
  - a new version doesn't change earlier periods;
  - a retroactive amendment requires its own approval and shows both calculations;
  - a mixed kit keeps component attribution.
- **Risks:** terms arrive incomplete (the model stores `unknown` per field).
- **Decisions:** B13 and the §3 questions in commercial-agreements.md.

## M6 — Product expense attribution
- **Objective:** record marketing, fulfilment and transaction expenses and attribute them
  honestly.
- **Scope:**
  - expense registry, manual entry, CSV import (idempotent on source + external ID);
  - attribution methods with an explicit unallocated remainder;
  - estimated contribution in Product Portfolio;
  - hand-off of the actual contribution design to `shop_analytics`.
- **Dependencies:**
  - M3;
  - `shop_ingestor` deployed with line-item variant IDs, discount allocations and tax
    (Ingestion Agent) for anything order-based;
  - an ADR in `shop_analytics`.
- **Acceptance:**
  - PPC attribution: direct, by revenue, by units, manual;
  - unallocated expense stays unallocated;
  - ROAS and break-even ROAS are labelled attributed vs blended;
  - advertising is never inside gross margin.
- **Risks:** attribution precision is limited by data. Never fabricated.
- **Decisions:** which expense categories are tracked first; attribution defaults.

## M7 — Analytics
- **Objective:** histories, supplier intelligence, portfolio profitability, completeness
  reporting.
- **Scope:**
  - item financial history charts;
  - supplier comparisons and spend;
  - deteriorating margins;
  - missing-cost report;
  - negative contribution;
  - by-agreement and owned-vs-collective views;
  - MXW reporting once terms exist.
- **Dependencies:** M3–M6; for order-based views, `shop_analytics` deployed.
- **Acceptance:** every chart value drills down to its records; the filters (supplier,
  SKU, product, collection, agreement, date range) work; and missing or pending data is
  shown as such.

## M8 — Future integrations
Google Ads and Meta Ads importers behind the M6 import interface; 3PL fee import;
accounting export; outbox events (architecture.md §5); optional Shopify cost sync as a
separate service under its own ADR (architecture.md §7).

## Testing strategy

Same harness as today: embedded Postgres per test, the synthetic Shopify fake, the
pinned Chromium for browser tests, and a fixed clock. New fakes:
- an in-memory **S3**;
- a **Claude client fake** that replays recorded, schema-valid responses for each
  synthetic document;
- a failure-injecting variant for timeouts, schema violations and refusals.

No test calls Bedrock. An opt-in `make eval-extraction` runs the real model over the
synthetic fixture set and reports field-level accuracy; it is never part of
`make verify`.

**Synthetic fixtures** (`testdata/invoices/`, generated, never real documents) reproduce
the observed patterns:
- rounded printed prices with authoritative totals;
- invoice-level DDP freight and a rounding discount;
- a proforma with deposit and sets;
- swapped colour SKUs;
- per-side items;
- a line without any SKU;
- mixed cells;
- a multi-page scan;
- a credit note;
- a revised invoice;
- a non-USD invoice;
- a document containing injected instructions.

| Required test (brief §19) | Milestone | Kind |
|---|---|---|
| PDF, image, multi-page ingestion | M2 | integration (fakes) + browser upload |
| Duplicate detection (hash; supplier + number + revision) | M2/M3 | integration |
| Failed extraction and retry, manual entry | M2 | integration |
| Prompt-injection document produces only a draft, no action | M2 | integration |
| Supplier identity reconciliation (aliases) | M3 | unit + integration |
| Exact SKU match; contradicted SKU; ambiguous match | M3 | unit + browser |
| Pack-quantity normalisation | M3 | unit (property tests on rationals) |
| Invoice total reconciliation | M2 | unit |
| Currency conversion | M3 | unit |
| Historical supplier changes; historical cost changes | M3 | integration |
| Retroactive corrections; revised invoices | M3 | integration |
| Freight allocation (each method, remainders, late arrival) | M4 | unit + integration |
| Kit cost; missing component cost; historical BOM | M4 | unit + integration |
| Historical selling prices | M3/M4 | integration (sync) |
| PPC attribution; unallocated expenses | M6 | unit + integration |
| MXW versioning; unknown MXW terms; mixed-ownership kits | M5 | integration + browser |
| Authorization per route and role; audit rows for every write | each | `TestRoutes_*`, `TestAuthorization_*` |
| Append-only (no UPDATE/DELETE grants on financial tables) | M3 | migration test |
| No float in money packages; no document content in logs | M2 | static check + log-sink test |

Every new test is added to the service's acceptance matrix, enforced by
`TestAcceptanceMatrix_ReferencesRealTests`.

## Migration and deployment
- **Migrations:**
  - expand-only and numbered from 0004;
  - existing tables gain nullable columns only;
  - `supplier_inventory_items` is backfilled into relationships and left in place
    (contract later, by ADR).
- **Releases:**
  - each milestone is a normal release behind `FINANCE_ENABLED`;
  - the worker Deployment arrives with M2;
  - rollback = revert the promotion; data stays.
- **Infrastructure PRs** prepared, not applied:
  - `terraform` module bump if needed;
  - `eks-prod` (bucket, IAM, Bedrock access);
  - `eks-lifecycle` (retain);
  - `eks-prod-gitops` (worker, env);
  - `shop_keycloak` (roles, groups).
