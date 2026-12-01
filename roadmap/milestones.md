# Milestones

The [initial prompt](initial-prompt.md) broken into trackable milestones and tasks. Update
this file as work completes or scope changes — check a box only once it's actually true
(verified, not "should be done by now"). For day-to-day operating status (what's pushed vs.
local-only, what's currently broken), see [`../SESSION.md`](../SESSION.md) instead.

Status legend: ✅ done · 🟡 in progress / partially done · ⬜ not started

## Product vision (from the initial prompt — the north star, not a milestone itself)

```
Phase 1: "What happened?"     <- current focus, all milestones below serve this
Phase 2: "Why did it happen?"
Phase 3: "What should I do?"
Phase 4: "Do it for me."
```

---

## Milestone 0 — Foundation & governance ✅

- [x] Inspect existing `terraform` and `eks` conventions before creating anything
- [x] Design the implementation plan (repos, modules, Terragrunt hierarchy, cost estimate,
      MVP compromises) and get it approved before writing code
- [x] Design tag-based Terraform module versioning (`<module-path>/vMAJOR.MINOR.PATCH`,
      `make release`) — see [`docs/terraform-versioning.md`](../docs/terraform-versioning.md),
      [ADR-0010](../docs/adr/0010-terraform-module-versioning.md)
- [x] Decide repo boundaries: 5 repos (`shop_platform`, `shop_ingestor`, `shop_analytics`,
      `shop_notifier`, `shop_docs`) — not 6+ per-service repos, not 1 monorepo
- [x] Create the 5 `shop_*` GitHub repos, public, governed by
      [`github_policy-as-code`](https://github.com/hegarty/github_policy-as-code)
      (branch protection, TruffleHog, Dependabot, CodeQL) — see
      [ADR-0011](../docs/adr/0011-github-repo-governance-via-policy-as-code.md)
- [x] Create `shop_platform`: event envelopes, money (integer cents), timezone-aware period
      math, Redpanda/Postgres wrappers, OTel bootstrap, structured logging, fail-fast config
- [x] Correct two early decisions from the initial prompt, in conversation, before
      implementation: repo prefix `commerce-intel-` → `shop_`; repos private → public
- [x] Decide the new shared cluster (`eks-prod`) is separate from the personal-lab
      `eks-dev` cluster, but explicitly *not* commerce-intel-scoped — see
      [ADR-0004](../docs/adr/0004-single-eks-cluster.md)
- [x] Write the initial architecture doc set (`architecture.md`, `event-model.md`,
      `database-model.md`, `security.md`, `observability.md`, `cost-model.md`,
      `disaster-recovery.md`) and ADR-0001 through ADR-0010

## Milestone 1 — Data pipeline (code) ✅

- [x] Confirm, via live Shopify documentation (not assumption), exactly how to distinguish
      a Shopify Collective order from a direct order and identify the partner (tags —
      `"Shopify Collective"` + one partner-name tag) — see `event-model.md`'s citations
- [x] Confirm the money-field derivation against Shopify's current GraphQL Admin API
      schema (no single "pre-discount total" field exists; gross sales is summed from line
      items) — corrected once already after the initial pass got this wrong
- [x] `shop_ingestor`: webhook receiver — HMAC verification, idempotency (webhook-delivery-ID
      based), raw S3 archival, publish to `shopify.orders.raw`
- [x] `shop_ingestor`: normalization — Collective channel/partner classification, money-field
      derivation, upsert to Postgres, publish `commerce.order.*` to `shopify.orders.normalized`
- [x] Decide webhooks are treated as change notifications (re-fetch via GraphQL) rather than
      parsing the webhook body directly — see
      [ADR-0012](../docs/adr/0012-webhook-as-change-notification.md)
- [x] `shop_ingestor`: reconciliation job against Shopify's Admin GraphQL API, with overlap
      window, intended as a Kubernetes CronJob
- [x] `shop_analytics`: generic `Job`/`Registry` worker framework — new analytics capability
      is a new `Job` implementation, not a new service — see
      [ADR-0008](../docs/adr/0008-generic-analytics-worker-framework.md)
- [x] `shop_analytics`: scheduler (cron-driven, tenant-timezone-aware, emits
      `analytics.jobs`, never computes analytics itself)
- [x] `shop_analytics`: **`sales.channel.breakdown`**, the platform's first required
      analytics job — output verified byte-for-byte against the original brief's worked
      example (Shop $6,842 / Collective $3,412 across 4 partners / 45 orders / AOV $227.87)
- [x] `shop_notifier`: consumes `notifications.requested` (published alongside, not instead
      of, `analytics.results`), formats via `internal/format` (SMS-style output matches the
      brief's example exactly), delivers via a vendor-agnostic `Sender` interface
- [x] All four Go repos: unit tests (table-driven where the logic branches on input shape),
      `golangci-lint`, `govulncheck`, Docker images, CI wired to each repo's governance

## Milestone 2 — Infrastructure realized 🟡 (all but the two app secrets)

Checked against live AWS (account 868150784168) and GitHub on 2026-11-29. The cluster
side is tracked in detail in `eks-prod`'s own `SESSION.md`/`ROADMAP.md`; this list only
records what this platform depends on.

- [x] Design the `eks-prod` Terragrunt tree: networking (single NAT), EKS (pure API auth
      mode), Karpenter (Spot-first), Cilium, cert-manager, Redpanda (single broker),
      self-hosted kube-prometheus-stack/Loki/Tempo/OTel Collector, plus
      `workloads/commerce-intel/` for this project's own RDS/S3/ECR/secrets/Pod Identity
- [x] Design new generic Terraform modules: `eks/pod_identity`, `eks/karpenter`,
      `rds-postgres`, `secrets-manager`, `budgets`; generalize `eks/addons/helm`; fix a
      pre-existing bug in `eks/storage_class`; add lifecycle/tagging support to `s3`,
      `ecr`, `networking/security_groups`
- [x] Commit and push all three infrastructure repos (`terraform` PR #4, `eks` PR #5,
      new `eks-prod` repo + bootstrap commit + governance) — done 2026-09-20, after these
      sat local-only long enough to be the platform's biggest risk (see `SESSION.md`)
- [x] Merge `terraform` PR #4 and `eks` PR #5 — both merged 2026-09-20
- [x] Tag every `terraform` module referenced by `eks-prod` — done 2026-11-28 (17 modules
      at `v1.0.0`, plus `eks/cluster` and `eks/node_group` at `v1.1.0`). Planning all
      units with `$MODULE_SOURCE` unset, so every module came from GitHub by tag, matched
      the local-source plans exactly
- [x] Bootstrap `eks-prod`'s remote state (S3 bucket + DynamoDB lock table)
- [x] Replace the placeholder admin access-entry ARN — now the real
      `AWSReservedSSO_org-admin_…` role
- [x] Apply the full `eks-prod` graph — done 2026-11-27 via
      [`hegarty/eks-lifecycle`](https://github.com/hegarty/eks-lifecycle), not by hand
      in `docs/deployment.md`'s old order. Live: EKS (k8s 1.37), Karpenter (spot-first,
      working), Cilium, cert-manager, single-broker Redpanda + console,
      kube-prometheus-stack, Loki, Tempo, OTel Collector + per-node `otel-agent` (logs and
      Kubernetes Events to Loki and CloudWatch), and the commerce-intel resources: RDS
      `commerce-intel` (available), S3 raw archive, 3 ECR repos, secrets, Pod Identity,
      budgets
- [x] Make the cluster disposable — done 2026-11-28/29. `eks-lifecycle down`/`up` (also
      the `eks-lifecycle-down`/`-up` CodePipelines) rebuild everything in-cluster with no
      manual steps. RDS, S3, ECR, Secrets Manager and EBS data volumes are retained, so
      **anything this platform deploys must survive a rebuild with no manual steps**
- [x] Grafana admin credential — now created automatically from Secrets Manager
      `eks-prod/grafana-admin` on every `up`; the manual `kubectl create secret` step is
      gone
- [ ] Populate `commerce-intel/shopify/devmoto` out-of-band — still an empty shell (no
      secret version) as of 2026-11-29. **Blocks `shop_ingestor`**, including running
      reconciliation as a backfill
- [ ] Populate `commerce-intel/sms-provider` — also empty; only needed once an SMS vendor
      is picked (Milestone 4)

## Milestone 2b — Daily backups ⬜ (before the ingestion path goes live)

Requested 2026-11-30, sequenced ahead of deploying `shop_ingestor` and its EventBridge/SQS
path. **Products and inventory only, S3 only** (revised 2026-12-01). Design:
[ADR-0015](../docs/adr/0015-daily-shopify-backups.md); code:
[`hegarty/shop_backup`](https://github.com/hegarty/shop_backup).

- [x] Create `shop_backup` repo, governed like the others; snapshot S3 layout + manifest
      contract
- [ ] Shopify GraphQL client (paginated): metafield definitions, products + variants,
      inventory levels per location — fields verified against the live schema
- [ ] `products.csv` writer (standard + metafield columns) and `inventory.csv` writer
- [ ] Lambda handler + manifest; EventBridge Scheduler daily trigger
- [ ] AWS in `eks-prod` (retained): backup bucket (versioning, Object Lock), Lambda, IAM,
      schedule, alarm
- [ ] Restore runbook, tested once against a development store

## Milestone 2c — Real-time catalog, inventory and customers ⬜

Design: [ADR-0016](../docs/adr/0016-real-time-catalog-inventory-and-customer-ingestion.md).
Lands with, or right after, the `shop_ingestor` deployment.

- [ ] Schema: `products`, `product_variants`, `locations`, `inventory_levels`, `customers`
- [ ] Webhook topics through EventBridge → SQS: `products/*`, `inventory_levels/*`,
      `customers/*`; re-fetch via GraphQL and upsert
- [ ] Canonical events: `inventory.changed`, `catalog.product.*`, `customer.*` (no PII in
      payloads)
- [ ] Reconciliation: periodic full pass over products, inventory and customers
- [ ] Customer erasure handling
- [ ] RDS snapshot export to S3 (customer-managed KMS key)

## Milestone 3 — Kubernetes packaging & observability ⬜ (next)

Deferred on 2026-09-20 until the infrastructure was in place, which it now is. This is
the current focus. Order: `shop_ingestor` first (it sits at the start of the pipeline,
owns the DB migrations, and is the only service that talks to Shopify), then
`shop_analytics`, then `shop_notifier`. All three ECR repos exist but are empty — no
image has been pushed yet.

- [ ] **Flux installed as an `eks-prod` platform add-on** — the deploy mechanism for all
      three apps. Decided 2026-11-29 (`eks-lifecycle` `ADR.md`, "Update: application
      deployment moves out"): `eks-lifecycle` owns the platform only, and Flux re-syncs
      the apps from Git after every `up`. Not built yet: no Flux unit exists in
      `eks-prod`, and the pipelines' Apps stages are placeholders. Per-app AWS resources
      (Pod Identity, RDS, S3, ECR, secrets) stay in `eks-prod`
- [x] Pick where the manifests live — `hegarty/eks-prod-gitops`, Kustomize, Flux syncs it
      with no credential ([ADR-0013](../docs/adr/0013-gitops-app-deployment-with-flux.md))
- [ ] GitHub OIDC provider + per-app ECR push-only roles in `eks-prod`
- [ ] CI (GitHub Actions) pushes `v`-prefixed images to ECR
      (`commerce-intel/shop-{ingestor,analytics,notifier}`); promotion is a human PR to
      `eks-prod-gitops` — no credential that can write that repo exists in CI
- [ ] `eks-lifecycle` teardown deletes app Kustomizations (prune) and waits before
      destroying Flux — required before the first app that creates a load balancer
- [ ] Helm charts or manifests for `shop_ingestor`, `shop_analytics`, `shop_notifier`
      (ServiceAccounts, EKS Pod Identity annotations, health probes, resource
      requests/limits)
- [ ] `CiliumNetworkPolicy` definitions matching the documented communication model
      (default-deny + explicit allow-list per service)
- [ ] Shopify webhooks via EventBridge → SQS ([ADR-0014](../docs/adr/0014-shopify-webhooks-via-eventbridge-and-sqs.md)):
      partner event bus association, rule, queue + DLQ in `eks-prod`; replace
      `shop_ingestor`'s HTTP receiver with an SQS consumer; alert on queue age and DLQ depth.
      (Replaces the planned Cilium Gateway API endpoint and NLB.)
- [ ] Apps emit JSON logs, so Loki `| json` and CloudWatch Insights fields work with no
      regexes (the log pipeline itself is already live)
- [ ] Any admission webhook an app adds must run `hostNetwork`: Cilium runs in overlay
      mode and the EKS control plane can't reach pod IPs (same constraint as
      cert-manager's webhook — see `eks-prod/SESSION.md`)
- [ ] Grafana dashboards: platform overview, Shopify ingestion, Redpanda health, analytics
      workers, PostgreSQL health, notifications, Cilium/Hubble network visibility, and the
      business dashboard (sales today, shop/Collective split, partner breakdown, AOV)
- [ ] Verify OTel instrumentation actually reaches Prometheus/Tempo/Loki once the
      collector and the three services are both deployed (code exists on both sides;
      never exercised end-to-end yet)

## Milestone 4 — Production cutover ⬜

- [ ] Pick and integrate a real SMS vendor behind `shop_notifier`'s `vendor.Sender`
      (ships today with only a log-and-don't-send default — deliberate, not an oversight)
- [ ] Deploy all three application services to `eks-prod`
- [ ] Register the real Shopify webhook against the `devmoto` store — only after
      `shop_ingestor` is deployed and verified healthy, never before, never automated
- [ ] End-to-end verification with a real order: webhook → normalize → store → scheduled
      analytics run → notification delivered → dashboards show it
- [ ] First real `sales.channel.breakdown` delivered to the actual business owner

## Milestone 5+ — Phase 2 and beyond ⬜

Not started, intentionally not detailed yet — revisit once Milestone 4 is live and stable.
Directional, from the initial prompt's future-scale section:

- [ ] Additional analytics jobs (`inventory.low_stock`, `orders.unfulfilled`,
      `customer.repeat_rate`, `profit.margin`, `product.performance`, ...)
- [ ] Additional notification channels (email, Slack) behind the existing `Sender`
      interface
- [ ] Real-time streaming consumers (large-order alerts, live revenue) alongside the
      scheduled path
- [ ] Second tenant onboarding — the point at which single-node Redpanda, single-AZ RDS,
      and the single NAT Gateway (ADR-0005, ADR-0006, and the cost-model's NAT tradeoff)
      should be revisited, not before
- [ ] Non-Shopify integrations (QuickBooks, Stripe, Meta/Google Ads, Klaviyo, ShipStation,
      GA4, ...) normalized into the same canonical `commerce.*`/future event families
- [ ] Web dashboard and public API surface consuming `analytics.results` directly
- [ ] Phase 2/3/4 of the product vision: "why," "what should I do," "do it for me"
