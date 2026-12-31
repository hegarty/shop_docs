# Agent topology

How work on the commerce-intel platform is divided between agents (Claude sessions or
people) and where each hands work to another. Read this before working on any one
service so a change in one repository doesn't silently break another's assumptions.

Each **agent** below is a maintenance role for one repository — not an autonomous
process. A fresh session picks a role, reads that repository's start-here files, and
stays inside its permitted write surface. Anything outside it is handed off.

Every session starts from [`../CONTEXT.md`](../CONTEXT.md) (the platform brief and the
rules for every agent), then picks its role here.

Legend: **[built]** exists and is verified; **[live]** built and running in production;
**[planned]** decided in an ADR, not built; **[proposed]** under discussion, no ADR yet;
**[inferred]** follows from code/ADRs but is not stated as a decision anywhere.

## Agent map (2026-12-30)

| Agent | Repository | Status | Owns | Hands off to |
|---|---|---|---|---|
| Platform Documentation | `shop_docs` | live | platform ADRs, CONTEXT, this map, SKU guideline | owning agent for behaviour |
| Shared Library | `shop_platform` | built | Go libraries every service imports | each consumer, for bumps |
| Ingestion | `shop_ingestor` | live (reconciler only) | orders, order lines, attribution in RDS `public` | Product Portfolio, Analytics (readers) |
| Product Portfolio | `shop_product_portfolio` | live | catalog projection, items, SKU reservations, suppliers, invoices, extraction, approved costs, item sales and margin; schema `product_portfolio` | Infrastructure, Deployment, Identity, Ingestion |
| API and App Front End | `shop_product_portfolio` (by path) | proposed ([plan](plans/api-and-app-frontend.md)) | `api/openapi.yaml`, `internal/api`, `internal/spa`, `web/`, `AllowedAPIWrites` | Product Portfolio (domain rules, writes), Identity, Deployment |
| Advertising | `shop_advertising` (private, empty; AWS units live 2026-12-31) | planned ([ADR-0022](adr/0022-advertising-service-google-ads-mvp.md), [plan](plans/advertising-intelligence/README.md)) | read-only Google Ads ingestion, product ad profiles, profit after ads, recommendations; later approved writes to Google Ads; schema `advertising` | Ingestion (UTM), Product Portfolio (costs, stock), Finance (cash), Identity, Infrastructure, Deployment |
| Analytics | `shop_analytics` | built, not deployed | scheduled analytics jobs | Notification |
| Notification | `shop_notifier` | built, not deployed | delivering notifications | none |
| Backup | `shop_backup` | live | daily catalog snapshots in S3 | Infrastructure |
| Identity | `shop_keycloak` | live | Keycloak realms, clients, roles, postdeploy suite | Infrastructure, Deployment |
| Infrastructure | `eks-prod` (+ `terraform`) | live | AWS resources for the cluster and services | Lifecycle |
| Lifecycle | `eks-lifecycle` | live | bringing eks-prod up and down; retain list | none |
| Deployment | `eks-prod-gitops` | live | desired app state (Flux), promotions | none |
| Account Baseline | `landingzone` | live | management-account resources: the Bedrock extraction invoker role | none |
| Governance | `github_policy-as-code` | live | branch protection, required checks | none |

```
                         ┌───────────── Owner (approves merges, applies, promotions) ─────────────┐
                         ▼                                                                        ▼
 Shopify (read-only) ──► Ingestion ──► RDS public (orders) ──► Product Portfolio ◄── Identity (Keycloak)
          │                                                   ▲      │       ▲
          └──────────────► Product Portfolio (catalog sync) ──┘      │       └── Account Baseline (Bedrock role)
                                                                     ▼
                                            [proposed] API and App Front End
 Infrastructure ─► Lifecycle (apply, retain)      Deployment (Flux) ─► staging ─► production
 Platform Documentation: CONTEXT, ADRs, this map ── read by every agent
```

## Platform at a glance

```
                       Shopify (system of record: products, variants, SKUs, prices, costs, orders)
         webhooks ─┬──────────────────────────┬─────────────── GraphQL Admin API (read-only)
   (EventBridge→SQS)│ [planned]; reconciler    │ daily [built]                 │ every 15 min [live]
                    │ every 30 min [live]      ▼                               ▼
             shop_ingestor              shop_backup (Lambda)        shop_product_portfolio
     orders + lines [live], catalog/  S3 snapshots (Object Lock)   catalog, items, reservations,
     inventory/customers [planned]                                suppliers, invoices → costs,
                    │ RDS public (read by Portfolio)               item sales and margin, operator UI
                    │ Redpanda events [planned]
                    ▼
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
- **Verification:** `make ci`. **Status:** reconciler live since 2026-12-29 (CronJob `shop-ingestor-reconcile`, every 30 min; full backfill of 3,778 orders). Webhook receiver not deployed. shop_ingestor#46 (requires `read_products`) is merged but not promoted.
- **Downstream reader:** Product Portfolio reads `orders` and `order_line_items` read-only for item sales.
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
- **Verification:** `make ci`; restores are manual. **Status:** live since 2026-12-03. Lambda `shop-backup-devmoto`, EventBridge schedule daily at 03:00 America/New_York; checked 2026-12-30: one run a day with no errors since 2026-12-03, a snapshot for every day, both alarms (`errors`, `no-snapshot`) OK.
- **Note:** snapshots are history, not live state; Product Portfolio may cite them as evidence (as the SKU guideline review did) but must not load them as its catalog.

### Product Portfolio Agent — `shop_product_portfolio`
- **Responsibility:** authenticated catalog list/detail (standalone, multi-variant, kits), items by SKU family with stock, sales, unit cost and gross margin, inventory history, unit economics, and the operator write workflows enumerated in `AllowedOperatorWrites` (`internal/web/surface_test.go`): SKU reservations, suppliers, invoice upload, re-extraction, review and approval into cost records (ADR-0020; its ADRs 0009–0011).
- **Start here:** its `docs/agent-brief.md`, `SESSION.md`, `docs/adr/`; platform ADR-0017 and ADR-0018.
- **Upstream:** Shopify via its own read-only app `DevMoto-ProductPortfolio` (interim, until the ingestor's ADR-0016 catalog exists); the SKU guideline in `shop_docs`; [planned] an authoritative kit BOM feed from Handled (none today → composition shown as unavailable).
- **Status:** live in staging and production; invoice extraction by Claude on Bedrock (Sonnet 5.6 default, Fable 5.2 on request); owner rules in its `docs/extraction-rules.md`.
- **Downstream:** operators (UI). [accepted, ADR-0020; built] cost intelligence ([cost-intelligence/](cost-intelligence/README.md)): invoice documents in S3, extraction via Claude on Bedrock, approved cost records, supplier relationships, agreements; a read-only `v_approved_unit_costs` view for `shop_analytics` P&L.
- **Authoritative data:** SKU reservations, suppliers and supplier ↔ inventory item links, and (interim) inventory observations. Everything else it shows is a projection of Shopify.
- **Writes:** only schema `product_portfolio` in RDS (reads the ingestor's `public` tables read-only). Operator writes: the workflows in `AllowedOperatorWrites`, each audited. Sync writes: the catalog projection, observations, kit composition, reconciliation. **Never Shopify** (enforced by code, scope check and tests).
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
- **Status:** live. Product Portfolio (web, extract worker, sync) in `commerce-intel` and `devmoto-staging`; shop-ingestor reconciler in `commerce-intel`. Promotions pin tag and digest; staging first, verified, then production.

### Identity Agent — `shop_keycloak`
- **Responsibility:** Keycloak for DevMoto (ADR-0019): realm configuration as code, images, roles such as `cost_approver`, the post-deploy verification suite, identity runbooks.
- **Start here:** its `CLAUDE.md`, `README.md`, ADR-0019, `docs/operations.md`.
- **Writes:** realm config (never users, credentials or keys), images. Never applies or promotes.
- **Verification:** `make verify`; `make verify-postdeploy` against staging before any production promotion.
- **Status:** live in staging and production.
- **Hands off to:** Infrastructure and Deployment Agents.

### Account Baseline Agent — `landingzone`
- **Responsibility:** management-account resources this platform uses: the Bedrock extraction invoker role and which models it may call; Bedrock data-retention settings are owner decisions recorded there.
- **Start here:** `landingzone/SESSION.md`, `README.md`.
- **Writes:** Terragrunt config. Plans only; the owner applies.

### API and App Front End Agent — `shop_product_portfolio` [proposed]
- **Responsibility:** the JSON API (`/api/v1`, OpenAPI 3.1, spec-first) over Product Portfolio's domain packages, and the single-page app (React, TypeScript) that replaces the server-rendered pages screen by screen, invoice review first.
- **Status:** planning. Plan: [`plans/api-and-app-frontend.md`](plans/api-and-app-frontend.md) (draft, for the owner's review). Becomes [planned] when its ADR 0012 is accepted.
- **Repository:** `shop_product_portfolio`, split from the Product Portfolio Agent by path. A separate repository is the alternative (plan, decision D9).
- **Writes:** `api/openapi.yaml`, `internal/api`, `internal/spa`, `web/`, `AllowedAPIWrites` (`internal/web/surface_test.go`), the Dockerfile's web stage, its ADR 0012 and the SPA rows of the acceptance matrix.
- **Never writes:** domain packages, migrations, workers, `AllowedOperatorWrites`. Those stay with the Product Portfolio Agent. A new domain function or workflow is requested from it as a hand-off.
- **Rules:** every API write maps to a workflow in `AllowedOperatorWrites`, with the same permission, audit, idempotency and version checks. Approval checks, extraction rules and allowed writes stay in the domain layer. The app displays checks and sends decisions; it never decides what is allowed.
- **Verification:** `make verify` (including the front-end build and tests, once added).
- **Hands off to:** Product Portfolio (domain changes, new workflows), Identity (API client scope and machine clients), Deployment (`API_ENABLED`, promotions, network policy).

### Advertising Agent — `shop_advertising` [planned]
- **Responsibility:** Google Ads reporting ingestion (API v26, read-only), versioned per-SKU advertising profiles, deterministic profit-after-advertising metrics, Claude-on-Bedrock recommendations for owner approval; from M6 only, approved changes to Google Ads through a guarded executor.
- **Status:** planned ([ADR-0022](adr/0022-advertising-service-google-ads-mvp.md), accepted 2026-12-30). Repository created private and empty. AWS units applied 2026-12-31 (eks-prod#55, retained by eks-lifecycle#33): secret, ECR `commerce-intel/shop-advertising`, push role, Pod Identity role `eks-prod-shop-advertising`. Governance waits for GitHub Pro (rulesets on private repos are refused on Free). MVP: `check`, `launch` (creates the campaign paused), `report`. The owner enables spend in the console.
- **Writes (once it exists):** its own repository; schema `advertising`. Never Shopify. Google Ads writes: the MVP's create-paused launch only (ADR-0022), then from M6 only approved changes, with a separate write service account.
- **Reads:** `public` orders and lines with UTM attribution (ingestor); `product_portfolio` approved costs and stock; [later] `finance` cash position.

### Governance — `github_policy-as-code`
- Branch protection, required checks, secret scanning for every repo (ADR-0011). A new repo is added there before its first PR is merged.

## Cross-cutting rules for every agent
The full list is in [`../CONTEXT.md`](../CONTEXT.md). In short:
- Tenant scoping on every table, event and query (ADR-0007).
- Secrets only in AWS Secrets Manager, read at runtime via Pod Identity; nothing secret in Git, env vars of manifests, or logs.
- Infrastructure is never applied by an agent; production state changes go through the user.
- Update the repo's SESSION.md at the end of a session that changes state; record durable decisions as ADRs; update this file when a responsibility, write surface or hand-off changes.
