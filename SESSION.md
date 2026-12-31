# SESSION.md — running context for Claude

Read this first if picking up this project cold (new terminal session, context loss, or a
different Claude session/agent). It's a living document — update it at the end of any
session that changes the project's state, and especially whenever a "known gap" below gets
closed or a new one is found. It is **public** (this repo is public): keep it to this
platform's own architecture and operating status, not anything a future paying customer
shouldn't see (there is currently no customer data in scope, so this is a low-stakes rule
today, but keep it in mind as tenants are onboarded).

**Last synced: 2026-12-30** (advertising: ADR-0022 accepted, plan and campaign proposal; draft plan for the JSON API and app front end; CONTEXT.md entry point and refreshed agent map; invoice cost intelligence live; see the 2026-12-30 update). **Before that 2026-12-29** (shop_ingestor deployed and backfilled; Product Portfolio item sales). **Before that 2026-12-28** (ingestor order lines, attribution and own Shopify app). **Previously 2026-11-29**, against live AWS (account 868150784168), GitHub, and
`eks-prod`/`eks-lifecycle`'s own `SESSION.md` files. Before this sync the file was last
updated 2026-09-20 and had fallen two months behind the infrastructure work. The cluster
repos keep their own detailed status; this file records only what this platform depends on.

## What this project is

A Shopify sales analytics and monitoring platform (`commerce-intel`), launching with one
tenant (a real Shopify business, referred to internally as `devmoto`) and designed from
day one to grow into a multi-tenant commerce-intelligence product. Full architecture:
[`docs/architecture.md`](docs/architecture.md). Why things are built the way they are:
[`docs/adr/`](docs/adr/README.md).

## Repositories

| Repo | Contains | Status |
|---|---|---|
| [`hegarty/shop_platform`](https://github.com/hegarty/shop_platform) | Shared Go library | ✅ implemented, CI green |
| [`hegarty/shop_ingestor`](https://github.com/hegarty/shop_ingestor) | Webhook receiver, normalization, reconciliation; order lines with variant/SKU/net sales and last-visit attribution (ADR-0021) | 🟢 reconciler deployed 2026-12-29 (every 30 min, `v20261229-34b2771d8e5f`); webhook receiver not deployed |
| [`hegarty/shop_analytics`](https://github.com/hegarty/shop_analytics) | Scheduler + analytics worker framework | ✅ implemented, CI green, **not deployed** |
| [`hegarty/shop_notifier`](https://github.com/hegarty/shop_notifier) | Notification delivery | ✅ implemented, CI green (log-only Sender), **not deployed** |
| [`hegarty/shop_backup`](https://github.com/hegarty/shop_backup) | Daily product + inventory backups to S3 (re-importable CSVs), Lambda outside EKS — ADR-0015 | 🟢 live since 2026-12-03 (Lambda `shop-backup-devmoto`, daily 03:00 New York, alarms OK) |
| [`hegarty/shop_product_portfolio`](https://github.com/hegarty/shop_product_portfolio) | Operator catalog view, items, SKU reservations, suppliers, invoices → approved costs, item sales and margin — ADR-0017, ADR-0020 | 🟢 production and staging `v20261229-70596ebb540d` (2026-12-29); syncing every 15 min |
| [`hegarty/shop_keycloak`](https://github.com/hegarty/shop_keycloak) | DevMoto identity: Keycloak realm config as code, images, post-deploy suite, runbooks — ADR-0019 | 🟢 staging and production live; postdeploy suite run before each Product Portfolio promotion |
| [`hegarty/shop_docs`](https://github.com/hegarty/shop_docs) | This repo — architecture, ADRs, runbook, roadmap | ✅ |
| [`hegarty/terraform`](https://github.com/hegarty/terraform) | Reusable Terraform modules (shared, not `shop_`-prefixed) | ✅ every module `eks-prod` uses is tagged |
| [`hegarty/eks-prod`](https://github.com/hegarty/eks-prod) | Terragrunt for the shared `eks-prod` cluster + commerce-intel's AWS resources | ✅ fully applied, live |
| [`hegarty/eks-lifecycle`](https://github.com/hegarty/eks-lifecycle) | Orchestrator that brings `eks-prod` up/down (CLI + CodePipelines) | ✅ public, in use |

`hegarty/eks` (the personal-lab `eks-dev` cluster) is no longer part of this platform's
path; its PR #5 merged 2026-09-20.

## Operating model

```
Application code (shop_platform, shop_ingestor, shop_analytics, shop_notifier, shop_docs):
  PR → CI (trufflehog + build required; lint/govulncheck/docker/CodeQL visible, not required)
  → merge (0 required reviews, solo maintainer) → main

Infrastructure (terraform, eks-prod, eks-lifecycle):
  Claude generates/validates locally (fmt, validate, hclfmt, plan) — NEVER applies.
  Applies run through eks-lifecycle, started by the user, either from a laptop or via the
  eks-lifecycle-up/-down CodePipelines (which apply eks-prod's main). Tag a terraform
  module (make release) before the eks-prod change that consumes it merges.

Application deployment (decided 2026-11-29, not built yet):
  GitOps via Flux, installed as an eks-prod platform add-on. eks-lifecycle stops at
  "platform ready"; Flux re-syncs the apps from Git after every `up`. App CI only pushes
  an image and changes Git — it never holds cluster credentials.
  See eks-lifecycle ADR.md, "Update: application deployment moves out".
```

Repository governance (branch protection, required checks, secret scanning, Dependabot,
CodeQL) is applied via
[`github_policy-as-code`](https://github.com/hegarty/github_policy-as-code)'s
`plan`/`apply`/`verify` cycle against a local policy override (not committed to any
`shop_*` repo — it sets `enforcement: active` instead of that tool's own `evaluate`
default, since this account isn't on GitHub Enterprise). See
[ADR-0011](docs/adr/0011-github-repo-governance-via-policy-as-code.md).

## Update 2026-12-30 — plan: advertising intelligence (draft PR)

- **[`docs/plans/advertising-intelligence/`](docs/plans/advertising-intelligence/README.md)**:
  a foot peg pilot campaign proposal (Standard Shopping) for the owner's approval, a console
  runbook (tracking checks, launch, monitoring, API access), architecture for a read-only
  Google Ads ingestion service, and roadmap M1–M8.
- **Found:** no Google Ads or Merchant Center integration anywhere on the platform. The
  ingestor's last-visit UTM attribution (`paid_search`) is the existing join point; a Final
  URL suffix puts the campaign ID in `utm_campaign`. Google retired developer tokens on
  2026-09-09. API access levels now belong to the Cloud project (Explorer is enough for
  reporting; Keyword Planner needs Basic, which needs brand verification).
- **Agent map:** an Advertising agent in `shop_advertising` is **planned** (ADR-0022, accepted 2026-12-30). The repository was created private and empty. On GitHub Free, rulesets on private repos return 403. The owner moves to Pro 2026-12-31, then governance runs `plan`/`apply`/`verify`. Note: `audit` reports the skipped repo as "compliant — no findings" (github_policy-as-code#20).
- **Owner done 2026-12-30:** Cloud project `devmoto-ads`, service account with Standard access in Google Ads, Explorer granted, key in `commerce-intel/google-ads/devmoto`.
- **2026-12-31, checked against AWS:** eks-prod#55 applied. The secret is imported into `secrets/google_ads_devmoto`; added ECR `commerce-intel/shop-advertising`, push role `github-shop-advertising-ecr-push` and Pod Identity role `eks-prod-shop-advertising` (association for SA `shop-advertising` in `commerce-intel`, only `GetSecretValue` on that secret). All four are retained (eks-lifecycle#33).
- **Open for the owner:** campaign approval and budget (CAMPAIGN_PROPOSAL §8); GitHub Pro and governance on shop_advertising. Not checked:
  the live Google account, feed and secrets (no access from this session). No code,
  infrastructure, campaigns or live systems changed.

## Update 2026-12-30 — plan: JSON API and app front end (draft PR)

- **[`docs/plans/api-and-app-frontend.md`](docs/plans/api-and-app-frontend.md)** is the
  draft plan for exposing Product Portfolio as `/api/v1` (OpenAPI 3.1, spec-first) and
  replacing its HTML pages with a React single-page app, invoice review first. It was
  read against shop_product_portfolio `70596eb`, shop_keycloak and eks-prod-gitops; no
  code or live systems changed.
- **Agent map:** the API and App Front End agent is proposed to work in
  `shop_product_portfolio`, split by path from the Product Portfolio Agent. It stays
  **proposed** until the owner accepts the plan.
- **Open for the owner:** decisions D1–D12 in section 10 of the plan. D12 is the standard
  `net/http` library with no web framework. The draft ADR-0022 also sets how services
  talk to each other: events, read-only views, or the owning service's REST API with
  client credentials. gRPC is used only if a later ADR adopts it.

## Update 2026-12-30 — shared context entry point and agent map

- **`CONTEXT.md`** is the starting point for every Claude session on the platform: what it
  is, where the state is, the owner's rules for every agent, how work flows, how to start a
  focused session. `CLAUDE.md` here imports it; service repositories import it with
  `@../shop_docs/CONTEXT.md` (shop_product_portfolio first).
- **`docs/agent-topology.md`** opens with an agent map (status, ownership, hand-offs) and
  adds the Identity, Account Baseline and proposed API and App Front End agents. Statuses
  corrected: the ingestor reconciler, Product Portfolio, Flux deployment and shop_backup
  are live. shop_backup (checked against AWS 2026-12-30): Lambda `shop-backup-devmoto`
  runs daily at 03:00 New York, no errors since 2026-12-03, a snapshot every day, alarms
  OK. Its README still said "AWS resources in review" (corrected in shop_backup).
- **Product Portfolio since 2026-12-29** (details in its `SESSION.md` and ADRs 0009–0011):
  invoice upload, extraction by Claude on Bedrock (Sonnet 5.6 default, Fable 5.2 on
  request; Fable needed Bedrock data retention `aws_review`, set by the owner), re-extract
  with a chosen model, review and approval into cost records, item unit cost and gross
  margin. Owner invoice rules (B16–B20): only required fields block, date-numbered
  invoices, every upload is an invoice, unambiguous lines matched automatically.
- **Proposed next:** an API and an app-style front end. A planning session writes the
  plan to `docs/plans/` as a draft PR.

## Update 2026-12-29 — shop_ingestor deployed and backfilled; item sales (ADR-0021)

- **shop_ingestor is deployed** (the reconciler only):
  - CronJob `shop-ingestor-reconcile` in `commerce-intel`, every 30 minutes, with the
    migrations in its init container (eks-prod-gitops#41);
  - image `v20261229-34b2771d8e5f` from the new `release` job;
  - push role and promoted-image ECR rule from eks-prod#53 (applied); eks-lifecycle#32
    retains the role.
- **Fixes needed first** (shop_ingestor#45):
  - DB credentials from Secrets Manager;
  - tenant registration (`orders` references `tenants`, and nothing created the row);
  - Shopify throttling waited out;
  - the reconciler no longer requires Redpanda;
  - backfill until one clean full run (`shopify_stores.backfilled_at`).
- **Backfill:** 3,778 orders, 0 failed.
- **Shopify app DevMoto-Ingestor:**
  - scopes `read_orders` and `read_products`;
  - Level 1 protected customer data; Read all orders.

  Setup lessons are in the ADR-0021 amendment: install the app, request Level 1, add
  `read_products`, and approve updated scopes in the store. shop_ingestor#46 makes
  `read_products` required and logs the granted scopes.
- **Product Portfolio** reads the ingestor's tables read-only for its item Sales section
  (shop_product_portfolio#54, its ADR 0011 step 4).
- **Not yet:** the webhook receiver and webhooks (EventBridge → SQS, ADR-0014),
  shop_analytics, shop_notifier.

## Update 2026-12-28 — ingestor ready for per-item sales (ADR-0021)

Requested by Product Portfolio's item pages (its ADR 0011: units sold, total to date and
attribution per SKU family).
- **Order lines and attribution** (shop_ingestor#42): every order line is stored with
  variant, product, SKU, kept quantity, discounts and net sales. Each order carries its
  last visit and a versioned channel (`paid_search` … `unknown`). The old line query
  was over Shopify's cost limit and lines were never written; both fixed.
- **Migrations collision fixed** (shop_platform#37, shop_ingestor#43, shop_analytics#29):
  `db.MigrateTable` with a table per service, serialized by an advisory lock.
- **Own Shopify app** (shop_ingestor#44): client credentials from
  `commerce-intel/shopify/devmoto/ingestor` (populated by the owner); short-lived tokens;
  `read_orders` required and any write scope refused at start-up.
- **eks-prod#52 applied** 2026-12-28: the secret is imported into Terraform (shell only),
  and the `eks-prod-shop-ingestor` role now reads it instead of
  `commerce-intel/shopify/devmoto`. Both units plan clean.
- **Owner, in Shopify:** the ingestor app needs `read_orders` and protected customer data
  access; `read_all_orders` for more than 60 days of history.
- Next: ingestor push role and CI `release` job, eks-prod-gitops manifests (migrate Job,
  reconciler CronJob), backfill by reconciliation, then Product Portfolio's read grant.

## Update 2026-12-15 — SKU guideline v1.3; GS1 barcodes requested

- **Existing SKUs are frozen** (owner decision): the 3PL uses them. Guideline v1.3
  governs new SKUs only and retires the mapping/migration sections; ADR-0018 is amended.
- **D1–D5 closed** as recommended (fitment codes + `RTM`, §4 table order, no `1PK`,
  `MXW-` only, `HDW` category). `shop_product_portfolio` implements v1.3 in the same
  release (`internal/skuguide`).
- **GS1 / UPC:** the 3PL asked for GS1 UPCs. `MXW-` and `DM-` are DevMoto's own brands,
  so DevMoto assigns GTINs for house, `MXW-` and `DM-` variants (about 417 variants);
  `sku-` Collective items keep their brand owners' barcodes. Still to decide: the
  prefix capacity and whether the 3PL also needs case-level GTIN-14s. Then: an ADR on GS1
  identifiers and a portfolio "assign GTIN" workflow, which needs its own ADR because
  it would be a third write workflow.

## Update 2026-12-14/15 — DevMoto production sign-in live; edge source allow-list

- **Production live (2026-12-14):**
  - Keycloak at `https://auth.devmoto.us`, with SES production access granted.
  - The owner was invited and enrolled a passkey in realm `devmoto`.
  - `eks-prod-gitops` #12 switched the Product Portfolio to OIDC sign-in at
    `https://app.devmoto.us`, and the owner signed in.
  - Rollout finding: the reused `session_key` in the operators secret wasn't valid
    base64. It was rotated, and the details are in ADR-0019 "Rollout status".
- **Source allow-list (ADR-0019 amendment 2026-12-14):**
  - The edge WAF now answers only the addresses in SSM `/eks-prod/edge/allowed-sources`
    (owner's home IP) plus the eks-prod NAT's current IPs. Everyone else gets 403.
  - Merged: `terraform` #35 (`edge/public_alb/v1.1.0`) and `eks-prod` #43. It takes
    effect on the next `eks-lifecycle up`. The owner ran `down` on the night of
    2026-12-14.
  - GitHub-hosted runners can no longer reach the hostnames, so run
    `make verify-postdeploy` locally.
- **Still to do:**
  - check the allow-list after the next `up`;
  - before any second user, a live check that a `devmoto-viewers` account can't write.
    Groups already map to app roles through `devmoto-app` client roles;
  - a startup check for the portfolio's session key;
  - a rate-based rule, managed rules and Keycloak release alerts before relaxing the
    allow-list.

## Update 2026-12-13 — DevMoto identity (Keycloak, ADR-0019 Accepted)

- **Live:** staging Keycloak `https://auth.staging.devmoto.us` (issuer
  `/realms/devmoto`) and the staging app `https://app.staging.devmoto.us` (OIDC sign-in,
  image `v20261213-bf8a8abeacc1`). `make verify-postdeploy` passed 22/22 on staging:
  passkey sign-in, token validation, app authorization and logout, and public exposure
  (admin/management paths 404, management ports closed, HTTPS only).
- **Edge:** retained ALB `devmoto-edge` + WAF `devmoto-edge-paths`; certificate for
  auth./app. (+ staging); all records hand-added to the `devmoto.us` zone (Gmail records
  untouched). `eks-lifecycle down` now also retains the internet gateway and public route.
- **Admin:** staging admin console via `kubectl port-forward` only; the owner's admin
  uses a hardware key; the bootstrap admin is retired.
- **Production:** database `keycloak` and secrets created; Keycloak prod is the
  `eks-prod-gitops` bootstrap PR (same digests as verified staging). Then the owner's
  prod admin and retiring prod's bootstrap admin.
- **Blocked on SES production access** (requested 2026-12-13): no invitation email can be
  sent, so no DevMoto user can enrol a passkey yet. The production app stays
  single-operator (port-forward) until a production user has enrolled; then
  `components/portfolio-oidc` publishes it at `https://app.devmoto.us`.
- Lessons, now in ADR-0019 "Amendments": master realm `frontendUrl`, Yubico attestation
  roots in the truststore, SES sandbox recipient checks.

## Update 2026-12-07/08 — Product Portfolio deployed (first app on eks-prod)

Live since 2026-12-08 01:41 UTC: `commerce-intel/shop-product-portfolio`, image
`v20261207-1056dcaf75fd@sha256:18bd13f3…` (linux/arm64), applied by the Flux Kustomization
`clusters/eks-prod/commerce-intel.yaml`. Migrations at version 2 in schema
`product_portfolio`; first sync 01:45: 211 products, 584 variants, 1,902 inventory
observations; kit composition unavailable (no BOM feed, by design). `live-smoke.sh` passed
(rollout, image pin, `/healthz` `/readyz`, `/catalog`, foreign Host → 421, last sync).
Access: `kubectl -n commerce-intel port-forward svc/shop-product-portfolio 8080:80`.

How it got there, and what each step taught (details in each repo's SESSION):
- **GitHub OIDC provider applied by hand** (ADR-0013 amendment 2026-12-07); the pipeline
  now plans it as "No changes".
- **Image push path built** (closes gap 8 for this app): push role
  `github-shop-product-portfolio-ecr-push` and the CI `release` job (shop_product_portfolio
  #13). Promotion is the human PR (eks-prod-gitops #5).
- **GitHub immutable OIDC subject.** New repos send
  `repo:OWNER@OWNER_ID/REPO@REPO_ID:ref:…`, not `repo:OWNER/REPO:ref:…`; the first push was
  refused. `github_oidc/role` v1.1.0 accepts the ID form (terraform#29, eks-prod#37). Check
  `gh api repos/OWNER/REPO/actions/oidc/customization/sub` before writing any trust policy.
- **eks-prod is arm64-only** (Karpenter pool requires arm64; system nodes t4g). The first
  image was built on an amd64 runner — never promote `v20261207-4bbd341cb8b5`. Release jobs
  build on `ubuntu-24.04-arm` and refuse a non-arm64 image (shop_product_portfolio #14).
- **Named `USER` vs `runAsNonRoot`.** The first rollout failed `CreateContainerConfigError`
  (the kubelet can't verify a named user is non-root). Fixed with UID 65532 in the
  manifests (eks-prod-gitops #6) and the Dockerfile (#15, with a test). Plain Docker smoke
  tests can't catch this.
- **eks-lifecycle waits instead of checking once** (eks-lifecycle #18): Verify re-checks
  until a deadline (a DaemonSet pod pinned to a node Karpenter removed failed a one-shot
  check); AppsUp waits for every Flux Kustomization to apply and be Ready. The read-only
  role needed RBAC to see Flux objects — `AmazonEKSViewPolicy` covers built-in kinds only
  (terraform#28, eks-prod#36).
- Not yet released: #15's merge produced no CI run (GitHub 502 during the merge), so the
  image with the numeric `USER` ships with the next merge to `main`. Not urgent — the
  manifests already set the UID.

## Update 2026-12-06 — Product Portfolio

- New service `shop_product_portfolio` (ADR-0017): read-only Shopify adapter (own app,
  interim until ADR-0016's catalog exists), catalog projection + inventory observations
  in schema `product_portfolio`, SKU reservations against the versioned guideline,
  suppliers. Full deterministic suite and container release check pass locally; see that
  repo's `SESSION.md`. Not deployed (see gaps 7–9).
- SKU guideline now versioned here: [`docs/sku-guideline/`](docs/sku-guideline/README.md)
  (v1.1 baseline, v1.2 evidence review with open decisions D1–D5; ADR-0018).
- Platform agent map: [`docs/agent-topology.md`](docs/agent-topology.md).
- Merged by end of day (nothing applied yet): eks-prod #30–#32 (Product Portfolio ECR,
  secrets, Pod Identity role; account GitHub OIDC provider), eks-lifecycle #12/#14
  (retain them), eks-prod-gitops #2/#3 (manifests, not wired into `clusters/eks-prod`),
  terraform #26 (`github_oidc/provider` + `github_oidc/role` v1.0.0), this repo #15–#17.
- Both Product Portfolio secrets were created by hand with values and then imported into
  Terraform state (eks-prod#31). Live check: RDS `commerce-intel` available (PG 16.13),
  never connected to; all app ECR repos empty; no GitHub OIDC provider until the next `up`.
- Product Portfolio runs in **single-operator mode** (no sign-in; port-forward is the
  access control) — its ADR 0003; ADR-0017 decision 7.

### Open proposals (discussed 2026-12-06, not decided — no ADR yet)
- **`shop_ingestor` as the single path for live Shopify data.** Recommendation: every live
  read from Shopify into the platform's stores goes through the ingestor (webhooks as
  change notifications + reconciliation polling, ADR-0012/0016); other services read its
  tables read-only and consume its events. Exceptions: `shop_backup` (independent by
  design, ADR-0015) and documented interim adapters with a handover (Product Portfolio,
  ADR-0017). Preconditions for the handover: ingestor tables carry inventory item IDs and
  unit cost, both `on_hand` and `available`, and inventory history is persisted from
  `inventory.changed` (proposed owner: Product Portfolio). Record as an ADR-0016 addendum
  once agreed.
- **Keycloak for user SSO.** Owner intends to deploy it. Points to settle first: it is
  unavailable while `eks-prod` is torn down (DB can live in the retained RDS); browser SSO
  needs a reachable hostname (no ingress today, ADR-0014); overlap with IAM Identity
  Center. Keep it separate from CI identity (GitHub OIDC). A cluster-scoped config repo
  name (not `shop_`-prefixed) fits the shared cluster.

## Current state (2026-11-29)

**Application code** — unchanged since 2026-09-20, and still complete for Phase 1:
- `sales.channel.breakdown` (the first analytics job, required for launch) matches the
  original brief's worked example exactly (Shop $6,842 / Collective $3,412 across 4
  partners / 45 orders / AOV $227.87) — see
  `shop_analytics/internal/jobs/sales_channel_breakdown_test.go`.
- Shopify Collective classification and money-field derivation in
  `shop_ingestor/internal/normalize` were built against Shopify's current GraphQL Admin
  API schema, checked against the live docs — see
  [`docs/event-model.md`](docs/event-model.md)'s citations.
- `shop_notifier` has only a log `Sender` (deliberate; see that repo's README).

**Infrastructure** — live, healthy, and rebuilt routinely:
- `eks-prod` (k8s 1.37) is fully applied: Cilium, cert-manager, Karpenter (spot-first,
  working), single-broker Redpanda + console, kube-prometheus-stack, Loki, Tempo, OTel
  Collector, and a per-node `otel-agent` that ships container logs and Kubernetes Events
  to both Loki (72h) and CloudWatch (30d).
- commerce-intel's own AWS resources exist: RDS `commerce-intel` (available), the S3 raw
  archive, ECR repos `commerce-intel/shop-{ingestor,analytics,notifier}`, Secrets
  Manager entries, Pod Identity roles for each service, and budgets.
- **The cluster can be thrown away and rebuilt.** `eks-lifecycle down`/`up` (or the
  `eks-lifecycle-down`/`-up` CodePipelines; their schedules exist but are disabled)
  destroys and rebuilds the cluster, nodes, NAT and everything in-cluster with no manual
  steps. RDS, S3, ECR, Secrets Manager, CloudWatch log groups and EBS data volumes are
  retained. **Consequence for this platform:** nothing deployed may depend on manual
  in-cluster setup. Anything in-cluster is gone after `down` and must come back by itself.
- The Grafana admin credential now comes from Secrets Manager `eks-prod/grafana-admin` on
  every `up`; the old `kubectl create secret` step no longer exists.

**Not done yet:**
- No app has ever run on the cluster. All three ECR repos are empty, and there are no
  charts/manifests, `CiliumNetworkPolicy`s, Gateway objects or app dashboards.
- Flux (the chosen app deploy mechanism) is not installed; `eks-prod` has no unit for it.
- `commerce-intel/shopify/devmoto` and `commerce-intel/sms-provider` are **empty shells**
  (no secret version). `shop_ingestor` can't reach Shopify until the first is populated.

## Known gaps (real, not hypothetical)

1. ~~**Shopify secret not populated.**~~ Closed 2026-12-28: the ingestor uses its own
   app's client credentials in `commerce-intel/shopify/devmoto/ingestor`, populated by the
   owner (ADR-0021). The app's Shopify grants were completed 2026-12-29.

2. **No app deployment path yet.** The decision is Flux; still to do are the Flux unit in
   `eks-prod`, where app manifests live, and CI pushing images to ECR.

3. **No real SMS vendor.** `shop_notifier` logs instead of sending. See that repo's
   README/CONTRIBUTING for how to add one behind `vendor.Sender`.

4. **Admission webhooks can't use pod IPs.** Cilium runs in overlay mode, so the EKS
   control plane can't reach pod IPs. Any validating/mutating webhook an app ships must
   run `hostNetwork` (cert-manager already does). See `eks-prod/SESSION.md`.

5. **Apps should log JSON.** The log pipeline is live, but Loki `| json` and CloudWatch
   Insights fields only work without regexes if the apps write structured JSON to stdout.

6. **Go directive inconsistency across the four Go repos** (still true): `shop_notifier`
   is `go 1.25.14`, the other three `go 1.25.0`. Harmless; converge on the next bump.

7. ~~**Shared `schema_migrations` collision.**~~ Closed 2026-12-28: each service has its
   own migrations table (`db.MigrateTable`, ADR-0021).

8. **Image push path exists only for Product Portfolio and shop_ingestor** (2026-12-08,
   2026-12-29). `shop_analytics` and `shop_notifier` each still need a push role
   (`workloads/commerce-intel/github_push/<app>`, `github_oidc/role` ≥ v1.1.0, with the
   repo's immutable subject) and a CI `release` job on an arm64 runner — copy
   shop_product_portfolio's. Their Dockerfiles must use a numeric `USER`.

9. **Product Portfolio owner actions remaining**: decide SKU guideline open decisions
   D1–D5 (reservations stay blocked until then). Deployed 2026-12-08. Done 2026-12-06: app created/installed,
   credentials stored and imported, repo enrolled in github_policy-as-code. The operators
   secret is unused in single-operator mode.

Closed since 2026-09-20, for the trail: infra repos uncommitted (fixed 2026-09-20);
`terraform`#4/`eks`#5 unmerged (merged 2026-09-20); no module tags (all tagged
2026-11-28); placeholder admin access-entry ARN (replaced with the real SSO role); remote
state not bootstrapped (done); Grafana secret created by hand (now from Secrets Manager);
the Dependabot-surfaced lint/Dockerfile CI bugs (fixed in shop_platform#11,
shop_ingestor#12, shop_analytics#10).

## Roadmap / next steps

See [`roadmap/milestones.md`](roadmap/milestones.md) for the full checklist. Milestone 2
is done apart from the two secrets; Milestone 3 is the current focus. Immediate next
steps:

1. ~~**User:** populate the Shopify secret and grant the ingestor's app~~ (done
   2026-12-28/29, ADR-0021).
2. Install Flux as an `eks-prod` platform add-on and decide where app manifests live.
3. `shop_ingestor` first (**reconciler deployed and backfilled 2026-12-29**; the
   webhook path remains) — it sits at the start of the pipeline, owns the DB migrations,
   and is the only service that talks to Shopify. Work: image to ECR, manifests
   (ServiceAccount for Pod Identity, probes, requests/limits), `CiliumNetworkPolicy`,
   and the EventBridge → SQS webhook path (ADR-0014) replacing the HTTP receiver. Then run reconciliation to backfill real orders
   **before** any webhook is registered.
4. `shop_analytics`, then `shop_notifier` (log-only Sender is fine at first), reusing the
   ingestor's patterns.
5. Grafana dashboards, and check that OTel telemetry from the apps actually arrives in
   Prometheus/Tempo/Loki.
6. **User decisions:** pick an SMS vendor; register the real Shopify webhook once
   `shop_ingestor` is deployed and verified healthy (`docs/deployment.md` §6, run by the
   user, never automated).

## Where to look for more

- [`roadmap/`](roadmap/README.md) — the original brief (`roadmap/initial-prompt.md`) and
  its milestone breakdown (`roadmap/milestones.md`).
- `eks-prod/SESSION.md` and `eks-prod/ROADMAP.md` — cluster-level detail: teardown/rebuild
  rules, storage, ordering, everything found by running it against live AWS.
- `eks-lifecycle/SESSION.md` and `ADR.md` — the orchestrator, its pipelines, and the Flux
  decision.
- `docs/architecture.md`, `docs/event-model.md`, `docs/database-model.md`,
  `docs/security.md`, `docs/observability.md`, `docs/cost-model.md` — the "why" behind
  everything.
- `docs/adr/` — one-decision-at-a-time rationale.
- `docs/deployment.md` — the runbook.
- Each `shop_*` repo's own `README.md` — service-specific detail this file doesn't
  duplicate.
