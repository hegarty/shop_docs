# Agent topology

How work on the commerce-intel platform is divided between agents (Claude sessions or
people) and where each hands work to another. Read this before working on any one
service so a change in one repository doesn't silently break another's assumptions.

Each **agent** below is a maintenance role for one repository — not an autonomous
process. A fresh session picks a role, reads that repository's start-here files, and
stays inside its permitted write surface. Anything outside it is handed off.

Legend: **[built]** exists and is verified; **[planned]** decided in an ADR, not built;
**[inferred]** follows from code/ADRs but is not stated as a decision anywhere.

## Platform at a glance

```
                       Shopify (system of record: products, variants, SKUs, prices, costs, orders)
         webhooks ─┬──────────────────────────┬─────────────── GraphQL Admin API (read-only)
   (EventBridge→SQS)│ [planned]               │ daily [built]                 │ every 15 min [built*]
                    ▼                         ▼                               ▼
             shop_ingestor              shop_backup (Lambda)        shop_product_portfolio
     orders [built], catalog/        S3 snapshots (Object Lock)   catalog projection, inventory
     inventory/customers [planned]                                observations, SKU reservations,
                    │ Redpanda events                             suppliers, operator UI
                    ▼                                                    * built; not deployed
     shop_analytics ──► shop_notifier
                    ▲
     shop_platform (shared Go library) — imported by every Go service
     eks-prod / eks-lifecycle / eks-prod-gitops / terraform — where and how it all runs
```

## Agents

### Platform Documentation Agent — `shop_docs`
- **Responsibility:** architecture, ADRs, runbook, this topology, the versioned SKU guideline.
- **Start here:** [`SESSION.md`](../SESSION.md), [`adr/`](adr/README.md).
- **Authoritative data:** platform decisions (ADRs); SKU guideline editions ([sku-guideline/](sku-guideline/README.md)).
- **Writes:** documentation only. Never code, infrastructure or live systems.
- **Verification:** `./scripts/check-sku-guideline.sh`; trufflehog in CI.
- **Hands off to:** the owning service agent for any behaviour change an ADR implies.

### Shared Library Agent — `shop_platform`
- **Responsibility:** event envelopes, money, period math, Postgres/Redpanda wrappers, OTel, logging, config.
- **Start here:** `README.md` (no SESSION.md yet).
- **Upstream:** none. **Downstream:** every Go service imports it.
- **Writes:** library code. A breaking change needs a coordinated bump in each consumer.
- **Verification:** `make test` / `make lint`.
- **Migrations:** services sharing a schema use `db.MigrateTable` with their own bookkeeping table ([ADR-0021](adr/0021-ingestor-order-lines-attribution-and-own-app.md); fixes ADR-0017's "Finding").

### Ingestion Agent — `shop_ingestor`
- **Responsibility:** Shopify webhooks via EventBridge→SQS (ADR-0014), raw archive, normalization, reconciliation. Orders with per-line variant/SKU/net sales and last-visit attribution [built, ADR-0021]; catalog, inventory and customers [planned, ADR-0016]. Signs in as its own read-only Shopify app (client credentials).
- **Start here:** `README.md`; ADR-0012, 0014, 0016, 0021.
- **Upstream:** Shopify (webhooks + read-only GraphQL), SQS. **Downstream:** RDS core tables, Redpanda `commerce.*` events → `shop_analytics`; [planned] `catalog.*`, `inventory.changed` → `shop_product_portfolio`.
- **Authoritative data:** orders and (planned) live catalog/inventory/customer state in RDS `public`.
- **Writes:** its own tables in `public` (`tenants`, `shopify_stores`, `orders`, …), S3 raw archive, Redpanda. Never Shopify.
- **Verification:** `make ci`. **Status:** not deployed.
- **Hands off to:** Product Portfolio Agent when ADR-0016 catalog/inventory lands (catalog source handover, ADR-0017 §3).

### Analytics Agent — `shop_analytics`
- **Responsibility:** scheduler + analytics job framework (`sales.channel.breakdown` first).
- **Upstream:** RDS orders (from the ingestor), Redpanda. **Downstream:** results → `shop_notifier`.
- **Writes:** `job_schedules`, `analytics_jobs`, `analytics_results` in `public`.
- **Verification:** `make ci`. **Status:** not deployed. [planned] realized P&L once approved costs exist.

### Notification Agent — `shop_notifier`
- **Responsibility:** delivering notifications (log-only sender today).
- **Upstream:** analytics results/events. **Writes:** `notification_channels`; external sends via a vendor [planned].
- **Verification:** `make ci`. **Status:** not deployed.

### Backup Agent — `shop_backup`
- **Responsibility:** daily product + inventory snapshots in Shopify's re-importable CSV formats (ADR-0015).
- **Start here:** `README.md`; ADR-0015.
- **Upstream:** Shopify (own read-only app `DevMoto-BackUps`). **Downstream:** S3 only — never RDS or Redpanda.
- **Writes:** `s3://commerce-intel-shop-backups-<acct>/<tenant>/<date>/` (Object Lock).
- **Verification:** `make ci`; restores are manual. **Status:** live (Lambda outside EKS).
- **Note:** snapshots are history, not live state; Product Portfolio may cite them as evidence (as the SKU guideline review did) but must not load them as its catalog.

### Product Portfolio Agent — `shop_product_portfolio`
- **Responsibility:** authenticated catalog list/detail (standalone, multi-variant, kits), inventory history, read-only unit economics, and the two operator write workflows: reserve a SKU; create a supplier and attach inventory items.
- **Start here:** its `docs/agent-brief.md`, `SESSION.md`, `docs/adr/`; platform ADR-0017 and ADR-0018.
- **Upstream:** Shopify via its own read-only app `DevMoto-ProductPortfolio` (interim, until the ingestor's ADR-0016 catalog exists); the SKU guideline in `shop_docs`; [planned] an authoritative kit BOM feed from Handled (none today → composition shown as unavailable).
- **Downstream:** operators (UI). [accepted, ADR-0020; building] cost intelligence ([cost-intelligence/](cost-intelligence/README.md)): invoice documents in S3, extraction via Claude on Bedrock, approved cost records, supplier relationships, agreements; a read-only `v_approved_unit_costs` view for `shop_analytics` P&L.
- **Authoritative data:** SKU reservations, suppliers and supplier ↔ inventory item links, and (interim) inventory observations. Everything else it shows is a projection of Shopify.
- **Writes:** only schema `product_portfolio` in RDS. Operator writes: `sku_reservations`, `suppliers`, `supplier_inventory_items`, `audit_events`. Sync writes: the catalog projection, observations, kit composition, reconciliation. **Never Shopify** (enforced by code, scope check and tests).
- **Verification:** `make verify` (isolated Postgres + pinned Chromium; full suite). Container release check: `scripts/container-smoke.sh`.
- **Hands off to:** Documentation Agent for guideline changes; Infrastructure/Deployment Agents for AWS resources and promotion; Ingestion Agent for the catalog-source handover.

### Infrastructure Agent — `eks-prod` (with `terraform` modules)
- **Responsibility:** Terragrunt for the shared `eks-prod` cluster and commerce-intel AWS resources (RDS, S3, ECR, secrets, Pod Identity roles).
- **Start here:** `eks-prod/SESSION.md`, `ROADMAP.md`.
- **Writes:** Terragrunt config. **Generates, validates and plans only — never applies**; applies run through `eks-lifecycle`, started by the user.
- **Hands off to:** Lifecycle Agent for anything that must survive `down` (retain list) or needs ordering.

### Lifecycle Agent — `eks-lifecycle`
- **Responsibility:** the orchestrator that brings `eks-prod` up/down; retain list and ordering in `lifecycle.yaml`.
- **Start here:** `SESSION.md`, `ADR.md`. **Verification:** `go test ./...`; `eks-lifecycle graph|plan` (read-only).

### Deployment Agent — `eks-prod-gitops`
- **Responsibility:** the cluster's desired application state, synced by Flux (ADR-0013).
- **Writes:** Kustomize manifests. No secrets in any form; promotion (image tag + digest) is a human PR; rollback is a revert.
- **Verification:** `./scripts/validate.sh` (kustomize + kubeconform + security rules), also over prepared `apps/*` trees.
- **Status:** no app wired in yet; `apps/commerce-intel/` (Product Portfolio) prepared.

### Governance — `github_policy-as-code`
- Branch protection, required checks, secret scanning for every repo (ADR-0011). A new repo is added there before its first PR is merged.

## Cross-cutting rules for every agent
- Tenant scoping on every table, event and query (ADR-0007).
- Secrets only in AWS Secrets Manager, read at runtime via Pod Identity; nothing secret in Git, env vars of manifests, or logs.
- Infrastructure is never applied by an agent; production state changes go through the user.
- Update the repo's SESSION.md at the end of a session that changes state; record durable decisions as ADRs; update this file when a responsibility, write surface or hand-off changes.
