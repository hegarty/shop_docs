# ADR-0017: Product Portfolio service — catalog view, SKU reservations and suppliers

## Status
Accepted (2026-12-06). Implementation:
[`hegarty/shop_product_portfolio`](https://github.com/hegarty/shop_product_portfolio)
(its own ADRs 0001–0006 record service-level detail). Builds on ADR-0007 (tenancy),
ADR-0013 (deploy by GitOps), ADR-0015/0016 (backup vs. live tracking).

## Context
Operators need one authenticated place to browse the Shopify catalog (products, variants,
SKUs, kits), see stock history and unit economics, reserve new guideline-conforming SKUs
before creating products in Shopify, and record which suppliers provide which inventory
items. Shopify remains the system of record for products, variants, SKUs, prices and
costs; operators create products in Shopify's admin.

What existed on 2026-12-06:
- **No live catalog or inventory in RDS.** ADR-0016 assigns `products`,
  `product_variants`, `locations` and `inventory_levels` to `shop_ingestor`, but that work
  is not built; the ingestor holds orders only and is not deployed.
- **`shop_backup`** reads products and inventory daily, but ADR-0015 forbids using backups
  as live state, and its queries do not fetch inventory item IDs.
- **No suppliers table** anywhere, and **no identity system** (ADR-0007 defers it).
- **No ingress** (ADR-0014): in-cluster UIs are reached by `kubectl port-forward`.

## Decision

1. **A dedicated repository and service, `shop_product_portfolio`.** It owns its schema,
   release and operating lifecycle, and none of the existing repos fits: the ingestor is
   an event pipeline with no UI, analytics is a job framework, backup is a Lambda outside
   the cluster.
2. **Read-only Shopify adapter, its own app (interim catalog source).** A Dev Dashboard
   app `DevMoto-ProductPortfolio` with `read_products`, `read_inventory`,
   `read_locations` only, client-credentials grant (as `shop_backup`). The adapter refuses
   any non-query document and the sync refuses to run if the app was granted a `write_*`
   scope. A CronJob syncs every 15 minutes into a **projection owned by Product
   Portfolio** keyed on Shopify GIDs.
3. **Handover when ADR-0016 lands.** Once `shop_ingestor` maintains live catalog and
   inventory state, Product Portfolio switches its catalog source to the ingestor's tables
   or `catalog.*` / `inventory.changed` events behind the same `catalog.Source`
   interface, and its own Shopify app is retired. Until then its inventory observations
   are the platform's only stock history and are owned by Product Portfolio.
4. **Suppliers live in Product Portfolio** (`product_portfolio.suppliers`,
   `supplier_inventory_items`), linked to stable inventory item IDs.
5. **Exactly two operator write workflows**: reserve a SKU; create a supplier and attach
   inventory items. Everything else the service writes (projection, observations, kit
   composition, reconciliation) is internal to the sync. The route table and allowed
   tables are enforced by its acceptance suite.
6. **Own Postgres schema in the shared RDS.** All tables, including its
   `schema_migrations`, in schema `product_portfolio` (see "Finding" below). No FK to
   `public.tenants`, which belongs to an undeployed service.
7. **Operator authentication — single-operator mode (amended 2026-12-06).** The owner is
   the only person with cluster access and the UI is reachable only by
   `kubectl port-forward`, so cluster access is the access control: no sign-in, every
   write audited under a configured `OPERATOR_ID`, CSRF/same-origin checks and a
   localhost-only Host check kept. A tested password sign-in (`AUTH_MODE=operators`,
   secret `commerce-intel/product-portfolio/devmoto-operators`) stays dormant. Switch to
   it, or to SSO via IAM Identity Center, **before anyone else gets cluster access**.
8. **Kit composition only from an authoritative BOM feed.** The guideline puts BOMs in
   Handled; no integration exists, so production shows composition as *unavailable*.
   A `-KIT` suffix is never treated as proof of composition.

## Implementation status (2026-12-06)
- Repository published and enrolled in `github_policy-as-code` (ADR-0011): active
  `main-trunk-protection` ruleset, required `trufflehog` + `build`, signed commits,
  secret scanning, Dependabot, CodeQL — verified against the GitHub API. Its `build` job
  spells out the `make verify` steps because the controller recognises Go CI only by a
  literal `go test`/`go build` and would otherwise overwrite an existing `ci.yml` (a
  controller gap to fix: recognise make-based CI, never overwrite).
- Shopify app `DevMoto-ProductPortfolio` created and installed by the owner; its
  credentials are stored in `commerce-intel/shopify/devmoto-portfolio` (created by hand,
  then imported into Terraform state, eks-prod#31). The first sync verifies the granted
  scopes (read-only).
- **Deployed 2026-12-08** (eks-prod-gitops #5, #6): `v20261207-1056dcaf75fd`
  (linux/arm64), single-operator mode, Flux Kustomization `commerce-intel`. Schema at
  migration 2; first sync loaded 211 products / 584 variants / 1,902 inventory
  observations; `scripts/live-smoke.sh` passed. Images are pushed by the repo's CI
  `release` job through GitHub OIDC (ADR-0013).

## Finding: shared `schema_migrations` collision (affects shop_ingestor and shop_analytics)
`shop_platform/db.Migrate` records versions in an unqualified `schema_migrations` table.
`shop_ingestor` (0001–0006) and `shop_analytics` (0001–0003) share database
`commerce_intel` and schema `public`, so whichever migrates second **skips** its
migrations 0001–0003 as "already applied". Neither has been deployed, so no data is
affected yet. Product Portfolio avoids it with its own schema. Fix before either deploys:
per-service schemas, or a service column in the bookkeeping table (owners:
`shop_platform`, `shop_ingestor`, `shop_analytics`).

**Resolved 2026-12-28 ([ADR-0021](0021-ingestor-order-lines-attribution-and-own-app.md)):**
each service records migrations in its own table (`shop_ingestor_schema_migrations`,
`shop_analytics_schema_migrations`) through `shop_platform/db.MigrateTable`.

## Consequences
- A second reader of Shopify's catalog API (with `shop_backup`) until the handover;
  acceptable at ~210 products every 15 minutes.
- New AWS resources in `eks-prod` `workloads/commerce-intel/`: ECR repository, two secret
  shells (retained across `eks-lifecycle down`), a Pod Identity role reading three secrets.
- Deploying needed the platform's image push path (ADR-0013: GitHub OIDC push roles);
  Product Portfolio was the first app to use it (2026-12-08).
- Invoice-derived costs, cost approval, manual stock adjustments and realized P&L are out
  of scope; the integration point is in [invoice-cost-integration.md](../invoice-cost-integration.md).
