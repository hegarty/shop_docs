# Cost intelligence — architecture

Part of the [cost intelligence proposal](README.md). Status: accepted 2026-12-17 (ADR-0020).

## 1. Components

```mermaid
flowchart LR
  subgraph Shopify
    SA[Admin GraphQL<br/>read-only app]
  end
  subgraph AWS["AWS (platform account)"]
    S3[(S3 financial-documents<br/>SHA-256 keys, Object Lock)]
    BR[Bedrock<br/>Claude, no tools]
  end
  subgraph PP["shop_product_portfolio (one image)"]
    WEB[portfolio<br/>UI + routes]
    WRK[extract-worker<br/>Deployment]
    SYNC[sync CronJob<br/>catalog + price history]
  end
  subgraph RDS["RDS schema product_portfolio"]
    CAT[(catalog_*<br/>price history)]
    FIN[(documents, extractions,<br/>invoices, cost_records,<br/>expenses, agreements)]
    JOBS[(document_jobs)]
    AUD[(audit_events)]
  end
  AN[shop_analytics<br/>later: actual P&L]
  ING[shop_ingestor<br/>orders]

  SA --> SYNC --> CAT
  WEB -- upload --> S3
  WEB -- enqueue --> JOBS
  WRK -- claim SKIP LOCKED --> JOBS
  WRK -- read bytes --> S3
  WRK -- document + schema --> BR
  WRK -- draft only --> FIN
  WEB -- review / approve --> FIN
  WEB --> AUD
  FIN -. read-only view .-> AN
  ING -. orders .-> AN
```

- **`portfolio` (existing Deployment)** serves the upload, review and approval screens
  and every catalog view. Uploads are streamed to S3 and recorded with a job row in one
  transaction (the row is committed only after the object exists).
- **`extract-worker` (new Deployment, same image, `cmd/extract`)**:
  - claims jobs with `SELECT … FOR UPDATE SKIP LOCKED`;
  - calls Bedrock and writes the draft extraction only;
  - retries with backoff, up to a limit, then marks the job `failed` with a reason an
    operator can see.

  It can't approve anything: approval routes exist only in `portfolio`, and its database
  role can write only `document_jobs`, `document_extractions` and `extraction_values`.
- **`sync` (existing CronJob)** additionally records **price and Shopify-cost change
  points**, the same way it records SKU history.
- **No Redpanda, no new queue.** Volume is tens of documents a month; Postgres gives
  transactional enqueue and visibility.

## 2. End-to-end flow (invoice → approved cost)

```mermaid
sequenceDiagram
  actor U as Operator (uploader)
  participant W as portfolio
  participant S as S3
  participant X as extract-worker
  participant B as Bedrock
  actor A as Approver
  U->>W: POST /documents (file, type hint)
  W->>W: sniff type, size limit, SHA-256
  alt same SHA-256 already stored
    W-->>U: "Duplicate of document #n" (no new record)
  else new
    W->>S: PUT documents/<sha256> (if absent)
    W->>W: INSERT documents + document_jobs (one tx, audited)
  end
  X->>W: claim job
  X->>S: GET bytes
  X->>B: document + extraction schema (no tools)
  B-->>X: JSON draft
  X->>X: schema-validate, deterministic checks
  X->>W: INSERT extraction (draft) + values + check results
  U->>W: review: correct values, match lines, set conversions
  W->>W: possible duplicate? (supplier + invoice no. + version)
  A->>W: POST /invoices/{id}/approve
  W->>W: re-run checks; refuse if any blocking issue
  W->>W: INSERT cost_records, supplier relationships,<br/>supplier SKU mappings, expenses (one tx, audited)
```

## 3. Approval state machine

```mermaid
stateDiagram-v2
  [*] --> uploaded
  uploaded --> extracting
  extracting --> extracted
  extracting --> extraction_failed
  extraction_failed --> extracting: retry
  extraction_failed --> in_review: manual entry
  extracted --> in_review
  in_review --> approved: approver, no blocking issues
  in_review --> rejected
  approved --> superseded: revised invoice or correction approved
  rejected --> [*]
```

**Blocking issues**, any of which stops approval:
- arithmetic doesn't reconcile beyond the tolerance (see
  [financial-methodology.md](financial-methodology.md) §2);
- a line is matched to an item with conflicting signals;
- a unit conversion is unconfirmed;
- currency is non-USD without an exchange rate;
- a possible duplicate is not resolved;
- the document is a proforma not marked final (B2).

Each line can instead be marked **unmatched / excluded**, with a reason. Its cost is then
counted in the document total but creates no cost record.

## 4. HTTP routes (contracts)

All routes are server-rendered HTML (the existing pattern), with CSRF on every form and
one permission per route. Writes are audited in the same transaction.

| Method & path | Permission | Writes | Milestone |
|---|---|---|---|
| `GET /documents`, `GET /documents/{id}` | `finance:read` | — | M2 |
| `GET /documents/{id}/file` | `finance:read` | — (short-lived presigned S3 URL; `Content-Disposition: attachment`) | M2 |
| `POST /documents` | `document:upload` | `documents`, `document_jobs` | M2 |
| `POST /documents/{id}/retry` | `document:upload` | `document_jobs` | M2 |
| `GET /invoices/{id}/review` | `cost:review` | — | M2 |
| `POST /invoices/{id}/draft` | `cost:review` | `invoice_review_edits` (corrections, matches, conversions; append-only) | M2–M3 |
| `POST /invoices/{id}/approve`, `/reject` | `cost:approve` | `invoices`, `invoice_lines`, `cost_records`, `supplier_*`, `acquisition_expenses` | M3 |
| `POST /cost-records/{id}/correct` | `cost:approve` | new `cost_records` row superseding the old | M3 |
| `POST /suppliers/{id}/aliases`, `/relationships` | `supplier:write` | `supplier_aliases`, `supplier_item_relationships` | M3 |
| `POST /expenses`, `/expenses/{id}/allocate` | `cost:approve` | `acquisition_expenses`, `expense_allocations` | M4 |
| `POST /agreements`, `/agreements/{id}/versions` | `agreement:approve` | `commercial_agreements`, `agreement_versions` | M5 |
| `POST /marketing-expenses`, `/marketing-expenses/import` | `expense:write` | `operating_expenses`, `expense_attributions` | M6 |
| `GET /inventory-items/{id}/financials` | `finance:read` | — | M3 |

**Machine-readable read endpoints** (JSON, same auth) for later integrations:
- `GET /api/v1/inventory-items/{gid}/cost?as_of=YYYY-MM-DD&basis=landed|purchase`
  returns the cost, its status (`approved|provisional|missing`), the method, the source
  records, currency and completeness;
- `GET /api/v1/inventory-items/{gid}/cost-history`.

## 5. Published contracts for other services

- **Read-only view** `product_portfolio.v_approved_unit_costs`:
  - columns: `tenant_id, inventory_item_id, supplier_id, effective_date, approved_at,
    currency, purchase_unit_cost, landed_unit_cost, landed_status, method_version,
    cost_record_id`;
  - granted `SELECT` to `shop_analytics`'s role only;
  - columns are append-only; a breaking change needs a new view name.
- **Events (deferred to M8, only if a consumer needs push):**
  - `product_portfolio.cost.approved` and `.cost.superseded`, published through a
    transactional outbox to Redpanda;
  - payload: `tenant_id`, `inventory_item_id`, `cost_record_id`, `effective_date`,
    `currency`, the cost amounts as decimal strings, and `method_version`;
  - documented in [event-model.md](../event-model.md) when built.

## 6. Governance, roles and audit

New Keycloak client roles on `devmoto-app`, granted through groups in `shop_keycloak`.
The app keeps only roles it knows (ADR 0008).

| Role | Permissions | Suggested group |
|---|---|---|
| `finance_viewer` | `finance:read` (costs, margins, documents, history) | `devmoto-finance` |
| `cost_reviewer` | `finance:read`, `document:upload`, `cost:review` | `devmoto-operators` |
| `cost_approver` | the above, `cost:approve`, `supplier:write` | `devmoto-admins` |
| `agreement_approver` (M5) | `agreement:approve` | `devmoto-admins` |
| `expense_editor` (M6) | `expense:write` | `devmoto-finance` |
| `admin` | everything | `devmoto-admins` |

**Viewing costs** becomes `finance:read`. Existing `viewer` users stop seeing cost and
margin (B5). The catalog shows "restricted" in those columns.

**Audit trail:**
- Every write inserts an `audit_events` row: actor = Keycloak subject; action,
  entity and a detail JSON without document contents.
- Approval records the approver, timestamp, the extraction ID, the method version and
  the full set of checks that passed.
- Corrections keep the original extracted value, the corrected value, who corrected it
  and why.

**Logging:**
- Never log document bytes, extracted values, prompts or model responses, or bank
  details.
- Log IDs, sizes, durations, token counts and outcome codes only.
- A test fails the build if a known synthetic secret string from a fixture reaches the
  log sink.

## 7. System of record and Shopify synchronisation

| Attribute | System of record | Notes |
|---|---|---|
| Product, variant, inventory item, SKU, list price | Shopify | Projected; price *history* recorded by Product Portfolio's sync |
| Shopify `unitCost` | Shopify | Shown only as a labelled fallback (B4); never treated as approved |
| Approved purchase and landed unit costs | Product Portfolio | Append-only `cost_records` |
| Suppliers, aliases, supplier ↔ item relationships, supplier SKUs | Product Portfolio | Effective-dated |
| Source documents and extraction drafts | Product Portfolio (S3 + RDS) | Drafts are never financial data |
| Commercial agreements | Product Portfolio | Versioned |
| Orders, transaction revenue, refunds | Shopify → `shop_ingestor` | |
| Actual profitability and attribution | `shop_analytics` | Reads costs through the view in §5 |

**Shopify write-back:** none. An approved cost could later be offered to Shopify's
`unitCost` by a separate service under its own ADR. Its policy would be: only `approved`
and `final` landed (or purchase) cost, only when it differs, and never overwriting a
value changed in Shopify after the last sync without a person confirming. Unapproved or
LLM-extracted values are never eligible.

## 8. UI and catalog integration

**Catalog list:**
- Unit Cost and Est. Gross Profit / Margin show with a status badge: `approved`,
  `provisional`, `Shopify (unverified)`, `missing`, or `pending terms` for MXW.
- The basis is shown, `landed` or `purchase`.
- Preferred supplier and the date of the latest approved cost are shown.
- Filters: missing cost, provisional, supplier, agreement classification.

**Inventory item → Financials tab:**
- current cost with every input expanded: source invoice and line, conversion,
  allocations, FX, method version;
- supplier relationships, preferred and alternatives, with effective dates;
- cost history table and a chart (purchase vs landed vs price);
- corrections and the audit trail.

**Document pages:**
- upload;
- queue with status and retry;
- review screen: the document on the left; extracted header and lines on the right, with
  page references; match candidates with evidence; conversion entry; check results;
  approve/reject.

**Supplier pages:**
- aliases, relationships over time, products, spend, and price history per item.

**MXW items:** "Commercial terms pending — profitability unavailable" until an approved
agreement version applies.

## 9. Deployment and migration

- **Migrations:** expand-only, through the existing init container (ADR 0007 in the
  service repo). New tables only. No changes to existing columns in M2–M3, except new
  nullable columns where needed.
- **Feature flag:** `FINANCE_ENABLED`. Routes are absent when it is false, so the image
  can ship before the infrastructure exists.
- **The worker** is a second Deployment in `eks-prod-gitops`
  `apps/commerce-intel/shop-product-portfolio/`, with replicas 1 and the same service
  account (or a narrower one). Promotion is the usual owner-merged PR.
- **Infrastructure hand-offs** (Infrastructure Agent; the owner applies):
  - the S3 bucket `commerce-intel-financial-documents-<acct>`;
  - the IAM statements on `eks-prod-shop-product-portfolio`;
  - Bedrock model access;
  - the `eks-lifecycle` retain entry.
- **Rollback:** revert the promotion. New tables are unused by the old image. Documents
  stay in S3.

## 10. Estimated operating cost

| Item | Estimate (USD/month) | Basis |
|---|---|---|
| S3 documents | < $0.10 | ~1–2 MB per document, tens per month, Object Lock |
| Bedrock / Claude extraction | ~$2–10 | ~10–20k input tokens and ~4–8k output per multi-page invoice (≈ $0.15–0.25 each at the Claude Opus 5.5 list price of $4 / $20 per million tokens; Bedrock pricing is separate and may differ), 10–40 documents a month, plus retries |
| LLM-assisted matching | < $2 | Only lines without an exact or known-mapping match; small prompts |
| Worker pod | ~$1–3 | 50m CPU / 128 Mi on existing Karpenter nodes |
| RDS | ~$0 | Thousands of rows a year; existing instance |

Total: roughly **$5–15/month** at current volume. The model choice is a cost lever, to be
measured on synthetic fixtures before going live (see [roadmap.md](roadmap.md), M2).
