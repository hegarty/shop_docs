# ADR-0020: Product cost intelligence lives in Product Portfolio

## Status
**Proposed (2026-12-16)** for the owner's review; no code yet. Extends ADR-0017. The
proposal is in [`docs/cost-intelligence/`](../cost-intelligence/README.md). It supersedes
the sketch in [invoice-cost-integration.md](../invoice-cost-integration.md), keeping its
ownership decision.

## Owner decisions (2026-12-17)
- Cost visibility moves to a new `finance_viewer` role (B5).
- Source documents are retained for at least 2 years (B10).
- Extraction uses Claude on Amazon Bedrock (B14).
- Documents arrive by browser upload only (B16).

The remaining decisions (B1–B4, B6–B9, B11–B13, B15) block later milestones.

## Context
DevMoto wants invoice-driven unit costs, supplier relationships and, over time, landed
cost, commercial agreements (MXW), expense attribution and profitability analysis. The
catalog's Unit Cost, Estimated Unit Gross Profit and Suppliers fields are mostly empty
today: 167 of 584 variants have a Shopify cost, and no supplier links exist.

The brief asks for an architectural justification before any new repository.

## Decision

1. **Same service, new modules.** Cost intelligence is built in `shop_product_portfolio`
   as separate packages:
   - `documents`, `extraction`, `invoices`, `matching`, `costs`, `landed`, `agreements`
     and `expenses`;
   - new tables in the `product_portfolio` schema;
   - a worker command in the same image.

   It is not a new repository or service, because:
   - every financial record joins on the inventory item GID, which Product Portfolio
     already projects and keeps stable across SKU and title changes;
   - suppliers and supplier ↔ item links already live there;
   - invoice approval must resolve lines to those items and suppliers in one audited
     transaction;
   - a separate service would copy the catalog projection or join across a service
     boundary for every screen and every approval;
   - its auth (Keycloak roles), audit trail, test harness and release path already meet
     the governance required.

   The boundary is revisited if a second consumer needs to *write* cost data, or when
   the ADR-0016 catalog handover happens.
2. **Ownership.**
   - **Product Portfolio** is the system of record for: source documents and their
     extraction drafts, approved cost records, supplier relationships, acquisition
     expenses and their allocations, commercial agreements, operator-entered marketing
     and fulfilment expenses, and a price history recorded from its own sync.
   - **`shop_analytics`** owns actual (transaction-based) profitability over orders. It
     reads approved costs through a published read-only view, once `shop_ingestor` is
     deployed and its line items carry variant IDs.
   - **Shopify** remains the system of record for catalog, SKUs, list prices and orders.
3. **No Shopify writes.** Product Portfolio stays read-only toward Shopify (ADR-0017).
   Synchronising an approved cost to Shopify is out of scope. If wanted later, it is a
   separate ADR, a separate app with `write_inventory` only, and a separate
   service.
4. **LLM extraction through Claude on Amazon Bedrock.** Access is through Pod Identity,
   so there is no API key secret and documents stay in the platform's AWS account. The
   call has no tools and returns a schema-validated draft. A person approves every
   financial record, and deterministic code does every calculation.
5. **Original documents in a dedicated S3 bucket:**
   - content-addressed by SHA-256;
   - encrypted, with versioning on and public access blocked;
   - Object Lock retention of at least 2 years (governance mode; owner decision
     2026-12-17), with no automatic deletion afterwards unless decided separately;
   - retained across `eks-lifecycle down`.
6. **Append-only financial history.**
   - Cost records, allocations and agreement versions are never updated in place.
   - Corrections and revisions supersede earlier records by reference.
   - Missing values are recorded as missing, never as zero.
7. **Write surface grows by milestone.** Each new operator write workflow is added by an
   amendment to Product Portfolio's ADRs, `AllowedOperatorWrites` and the acceptance
   matrix. ADR-0017 §5's "exactly two" becomes an enumerated list.

## Consequences
- **Infrastructure:**
  - one new S3 bucket and IAM permissions (S3 + `bedrock:InvokeModel` on approved model
    IDs) on the existing Pod Identity role;
  - Bedrock model access enabled in the account;
  - the bucket added to the `eks-lifecycle` retain list.

  These are hand-offs to the Infrastructure and Lifecycle agents.
- **Identity:** new Keycloak client roles (`finance_viewer`, `cost_reviewer`,
  `cost_approver`, later `agreement_approver`, `expense_editor`) and group mappings in
  `shop_keycloak`.
- **Dependencies on other teams:**
  - `shop_ingestor` must add variant and inventory item IDs, discount allocations and
    tax per line before transaction-level profitability is possible;
  - kit cost still depends on a BOM source.
- **Operating cost:** a few dollars a month at the expected invoice volume (see
  architecture.md §10).
