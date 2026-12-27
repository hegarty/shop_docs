# Product cost intelligence — proposal for review

**Status:** accepted 2026-12-17 (proposed 2026-12-16); build-out starts with M2. Decision
record: [ADR-0020](../adr/0020-cost-intelligence-in-product-portfolio.md). Supersedes the
earlier sketch in [invoice-cost-integration.md](../invoice-cost-integration.md).

**Immediate goal:** put approved, invoice-sourced unit costs and supplier relationships
into the existing Product Portfolio catalog, and lay a financial-data foundation that can
grow into landed cost, commercial agreements, expense attribution and profitability
analysis without rework.

| Document | Covers (brief deliverable #) |
|---|---|
| This page | Platform assessment (1), recommendation and service strategy (2, 3), business clarifications (12), risks (18) |
| [architecture.md](architecture.md) | Components, diagrams, API and event contracts (6), governance and approval (10), UI and catalog plan (13), Shopify and system-of-record rules, deployment (16), operating cost (17) |
| [data-model.md](data-model.md) | Entity-relationship diagram (4) and schemas (5) |
| [invoice-extraction.md](invoice-extraction.md) | Extraction workflow (7), LLM extraction schema (8), validation and security |
| [financial-methodology.md](financial-methodology.md) | Calculation methods (9): pack normalisation, landed cost, unit cost precedence, gross profit, kits, contribution |
| [commercial-agreements.md](commercial-agreements.md) | MXW and agreement design (11), questions for DevMoto |
| [roadmap.md](roadmap.md) | Milestones with acceptance criteria (14), testing strategy (15), migrations |

## 1. Existing platform assessment

What exists on 2026-12-16 that this work builds on:

| Capability | Where | State | Reuse |
|---|---|---|---|
| Catalog projection keyed on Shopify GIDs (product, variant, inventory item), SKU history incl. retired SKUs | `shop_product_portfolio` (`catalog_*`) | Live, 15-min sync | **Primary join key for every cost** (inventory item GID) |
| Supplier registry + supplier ↔ inventory item links (many-to-many, keyed on inventory item GID) | `shop_product_portfolio` (`suppliers`, `supplier_inventory_items`) | Live, operator workflow 2 | Extended, not replaced |
| Unit economics: exact decimals (`math/big.Rat`), explicit "missing" states, no figure on currency mismatch | `shop_product_portfolio/internal/economics` | Live (Shopify `unitCost` only) | Becomes the calculation core |
| Kit composition from an authoritative BOM only; kit cost = Σ qty × unit cost, incomplete when any input is missing | `shop_product_portfolio` (`kit_components`) | Built; **no BOM source in production** | Reused; needs history + a source |
| Roles from Keycloak groups, per-route permissions, CSRF, server-side sessions, `audit_events` in the same transaction as every write | `shop_product_portfolio`, `shop_keycloak`, ADR-0019 | Live (OIDC, 2026-12-14) | New roles, same mechanism |
| SKU guideline v1.3, MXW namespace, frozen legacy SKUs | `shop_docs/docs/sku-guideline`, `internal/skuguide` | Live | MXW classification seed; SKUs never rewritten |
| Orders + line items, Shopify Collective channel/partner classification | `shop_ingestor` (`orders`, `order_line_items`, `collective_partners`) | Built, **not deployed**; line items carry **no variant or inventory item ID**, no per-line discount or tax | Needed for actual (transaction) profitability, after changes |
| Scheduler + analytics job framework | `shop_analytics` | Built, not deployed | Home for order-level profitability later |
| S3 (raw archive, backups with Object Lock), Secrets Manager, Pod Identity, ECR, GitOps via Flux | `eks-prod`, `eks-lifecycle`, `eks-prod-gitops` | Live | Document bucket, LLM access role |
| Claude on AWS Bedrock | the AWS account (`bedrock-proxy` is a personal dev tool, not a platform service) | Available to the account | Extraction model access via Pod Identity, no API key |
| `shop_platform/money` | shared library | Integer minor units (cents) | **Not suitable** for unit costs, which need sub-cent precision; keep `big.Rat` + `NUMERIC` |

Gaps that matter:
1. **No price history.** The sync overwrites `catalog_variants.price` and Shopify
   `unitCost` on every run; only SKU history is kept.
2. **No transaction-level revenue per inventory item.** Order line items can't be joined to
   a variant, and the ingestor is not deployed.
3. **No kit BOM source** in production, and composition is replaced each sync (no history).
4. **The service's write surface is fixed at two workflows** (ADR-0017 §5, enforced by
   `TestRoutes_*`). Every new operator write below needs an ADR amendment and test changes.
5. **Financial data is visible to every signed-in role today.** The Shopify cost and
   margin show to `viewer`.

What the two sample documents the owner supplied show (kept private, not committed; the
patterns below are what the design must handle):
- One is a **proforma** (a quote with a deposit request), priced **DDP** with shipping
  shown as an explicit zero, quantities in **sets**, and **no SKU of either kind**.
  It carries a revision number and bank details.
- The other is titled "order information", not "invoice". It has a supplier part number
  and a **DevMoto SKU column** on most lines.
  - **Printed unit prices are rounded:** the line total, not qty × printed price, is the
    authoritative figure.
  - **Invoice-level charges:** freight on DDP terms and a rounding "discount" that brings
    the total to a round number.
  - **SKU and colour disagree on a pair of lines** (the DevMoto SKUs look swapped).
  - One line has no SKU at all.
  - Several items are sold **per side** while DevMoto may sell pairs.
  - The colour cell also contains the quantity.
- Both PDFs have a text layer, but meaning depends on tables and photos, so page images
  matter.

## 2. Recommendation

**Build cost intelligence inside `shop_product_portfolio` as new, separate modules.** Don't
create a new repository or service. See [ADR-0020](../adr/0020-cost-intelligence-in-product-portfolio.md)
for the full justification. In short:
- every cost, supplier relationship and agreement attaches to the inventory item GID that
  Product Portfolio already owns and keeps stable across SKU and title changes;
- a second service would have to copy that projection, or join across service
  boundaries for every screen;
- suppliers already live there, and invoice approval must resolve lines to those items
  and suppliers in one audited transaction;
- the auth, audit, test harness and release pipeline already meet the governance this
  brief asks for.

Split the work by kind of data:
- **Product Portfolio:** source documents, extraction drafts, approved cost records,
  supplier relationships, acquisition expenses, commercial agreements, operator-entered
  marketing and fulfilment expenses, price history, and *estimated* unit economics shown
  in the catalog.
- **`shop_analytics` (later):** *actual* transaction-based profitability and attribution
  over orders. It reads approved costs through a published, read-only view (see
  [architecture.md](architecture.md) §5) once the ingestor is deployed and its line items
  carry variant IDs.
- **Never Shopify writes.** Product Portfolio stays read-only toward Shopify. Writing a
  cost back to Shopify is out of scope; it would need its own ADR, its own app and a
  separate service (see [architecture.md](architecture.md) §7).

Keep it modest:
- one new S3 bucket;
- one Bedrock model permission;
- a worker process from the **same image**, with a Postgres-backed job queue;
- no new queue, broker, database or repository.

## 3. Business clarifications required

Decisions the owner needs to make. Each is tagged with the milestone it blocks, and the
proposed default is in brackets. The M2 decisions (B5, B10, B14, B16) were made on
2026-12-17; the M3 decisions (B1–B4, B6, B9, B12) on 2026-12-27
(shop_product_portfolio ADR 0010).

| # | Question | Blocks | Proposed default |
|---|---|---|---|
| B1 | Which **effective date** does a purchase cost take: invoice date, payment date or goods-received date? | M3 | **Decided 2026-12-27:** invoice date; a received date can be recorded later |
| B2 | Can a **proforma** produce an approved cost, or only a provisional one until the commercial invoice or full payment? | M3 | **Decided 2026-12-27:** **approved, the same as an invoice** (not provisional); a later commercial or revised invoice supersedes it explicitly |
| B3 | What should the catalog's **Unit Cost** field show (see [financial-methodology.md](financial-methodology.md) §4)? | M3 | **Decided 2026-12-27:** latest approved purchase cost, labelled (landed cost takes precedence once M4 ships) |
| B4 | Should **Shopify's existing `unitCost`** (167 of 584 variants) still be shown as a fallback, labelled "Shopify-entered, unverified"? | M3 | **Decided 2026-12-27:** yes, labelled "Shopify-entered, unverified", below any approved invoice cost |
| B5 | Who may **view** costs and margins? | M2 | **Decided 2026-12-17:** new `finance_viewer` role; `viewer` loses cost visibility |
| B6 | **Separation of duties:** may the person who uploads or reviews an invoice also approve it? | M3 | **Decided 2026-12-27:** allowed; each actor recorded; can be enforced per tenant later |
| B7 | **Default freight allocation** basis when weights are unknown: line value or quantity? | M4 | [Line value; per-expense override] |
| B8 | How are invoice-level **discounts and rounding adjustments** treated? | M4 | [Allocated by line value, like a negative charge] |
| B9 | How are **non-USD invoices** converted (rate source, which date)? | M3 | **Decided 2026-12-27:** manual rate + source + date required before approval; no automatic feed |
| B10 | **Retention** for financial source documents | M2 | **Decided 2026-12-17:** 2 years minimum (S3 Object Lock, governance mode); no automatic deletion afterwards unless decided separately |
| B11 | **Kit BOM source:** wait for Handled, or let operators maintain BOMs here (another write workflow)? | M4 | [Operator-maintained, versioned BOM until a Handled feed exists] |
| B12 | **Pack/unit conversions:** confirm how DevMoto sells "one side" items, sets and hardware packs | M3 | **Decided 2026-12-27:** set per supplier mapping at first approval, reused afterwards |
| B13 | **MXW** commercial terms ([commercial-agreements.md](commercial-agreements.md) §3), and whether MXW sales run through **Shopify Collective** | M5 | [Unknown → "Commercial terms pending — profitability unavailable"] |
| B14 | Is a **Bedrock** model-access enablement (Claude) in the platform account acceptable, rather than an Anthropic API key? | M2 | **Decided 2026-12-17:** Bedrock |
| B15 | **Backfill** price history from `shop_backup` snapshots (needs an ADR-0015 exception), or start history at go-live? | M4 | [Start at go-live] |
| B16 | Should document upload accept **email forwarding** later, or only browser upload? | M2 | **Decided 2026-12-17:** browser upload only |

## 4. Risks, dependencies and unresolved decisions

| Risk / dependency | Impact | Mitigation |
|---|---|---|
| Extraction errors on tables, rounded prices, photos and mixed scripts | Wrong costs | Nothing is approved without a person; deterministic arithmetic checks; line total authoritative; evidence per value |
| Prompt injection inside documents | Manipulated drafts | No tools on the extraction call; schema-only output; drafts are untrusted until approved; extractor has no Shopify or write credentials beyond its draft tables |
| Matching invoice lines to the wrong item (e.g. SKU and colour disagree) | Wrong item costed | Never auto-approve when signals conflict; a conflict blocks approval of that line |
| Unit mismatch (sets, pairs, "one side", packs of N) | Cost off by 2× or N× | Explicit, approved conversion per supplier mapping; no default of 1 without confirmation |
| Freight and duty double-counted (DDP in price *and* on a freight invoice) | Overstated landed cost | Every expense has a single source line; DDP terms flag "freight/duty included"; reviewer links shipments |
| Ingestor not deployed; line items lack variant IDs | No actual profitability (M6–M7) | Estimated economics first; ingestor changes handed to the Ingestion Agent |
| No kit BOM | Kit cost unavailable | B11 |
| MXW terms unknown | No MXW profitability | Agreement framework with an explicit "pending" state |
| Financial data visible to all roles | Confidentiality | B5 before M3 ships |
| Bank details in documents | Sensitive data at rest | Not extracted; document bytes encrypted in S3; access only through the app |
| Growth of write surface | Harder to reason about | Each workflow added by ADR amendment with route-surface tests, one milestone at a time |
