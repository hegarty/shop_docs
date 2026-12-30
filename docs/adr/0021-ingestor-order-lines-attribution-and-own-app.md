# ADR-0021: Ingestor order lines, last-visit attribution, own Shopify app and per-service migration tables

## Status
**Accepted (2026-12-28)** by the owner. Built, merged and **deployed 2026-12-29** (the
reconciler; the webhook receiver is not deployed yet). Extends ADR-0012 and ADR-0016. Resolves ADR-0017's "Finding: shared
`schema_migrations` collision". Requested by `shop_product_portfolio` ADR 0011 (item
pages: sales, total to date and attribution per SKU family; owner decisions J2 and J3).

| Change | Repo and PR | Merged |
|---|---|---|
| Order lines and attribution | shop_ingestor#42 | `31582e9` |
| Per-service migrations table | shop_platform#37, shop_ingestor#43, shop_analytics#29 | `310cc60`, `b21745f`, `a257d55` |
| Own Shopify app (client credentials) | shop_ingestor#44 | `8168cc1` |
| Secret unit and role grant | eks-prod#52 | applied 2026-12-28 |
| Deploy readiness: DB secret, tenant registration, throttling, backfill, release job | shop_ingestor#45 | `34b2771` |
| Push role, promoted-image ECR rule | eks-prod#53 (eks-lifecycle#32 retains the role) | applied 2026-12-29 |
| Reconciler CronJob | eks-prod-gitops#41 | `1f372bf` |
| Require `read_products`, log granted scopes | shop_ingestor#46 | `c0347f8` (not yet promoted) |

## Context
The owner wants a P&L view per item: units sold over time and to date, what they sold
for, and what the sales can be attributed to (search, organic, CPC, social). No sales
data exists in production. `shop_ingestor` owns orders but:
- never wrote `order_line_items`, and its line query (50 orders × 50 lines) was over
  Shopify's 1,000-point query cost limit;
- stored no variant, SKU, discount or refund detail per line, and no visit data per order;
- shared `public.schema_migrations` with `shop_analytics`, so whichever migrated second
  skipped its own 0001–0003;
- expected a long-lived `admin_api_token` in `commerce-intel/shopify/devmoto`, which was
  never populated. Product Portfolio's Shopify app lacks `read_orders`, and widening it
  would give the catalog service order and customer access it doesn't need.

## Decision

### 1. Every order line is stored with what was sold and what it earned
Each order upsert replaces the order's lines in one transaction (migration 0007):
- `variant_id`, `product_id` (Shopify GIDs, `NULL` when since deleted), `sku` as sold,
  `variant_title`;
- `quantity` (ordered) and `current_quantity` (excluding refunded and removed units);
- `price` (unit, before discounts), `original_total`, `discounts` (every allocation,
  order-level included) and `net_sales` (after all discounts, refunds excluded, before
  tax). Malformed amounts fail the order rather than storing zero.

The query pages orders 5 at a time with 20 lines each and fetches the rest of a long
order's lines separately, staying under the cost limit. Admin API version 2026-10.

### 2. Each order carries its last visit and a versioned channel
From Shopify's `customerJourneySummary.lastVisit` (last-visit attribution, owner
decision J3): `journey_ready`, source, source type (Shopify's MarketingTactic), visit
time, UTM parameters, and a derived `attribution_channel`:

`paid_search`, `paid_social`, `paid_other`, `organic_search`, `organic_social`, `email`,
`referral`, `direct`, `unknown`.

- The rules (`normalize.Attribute`) apply in order: paid (tactic AD/RETARGETING or a paid
  UTM medium, split into social, search or other), email, organic social, organic search,
  referral (affiliate, link or any referrer), direct, otherwise unknown.
- `attribution_version` (now 1) is stored with every row and bumped whenever the rules
  change, so older rows can be found and redone, as with the Collective
  `classification_version`.
- **Only the referrer's host and the landing page's path are kept.** Query strings can
  carry personal data and aren't needed to classify.
- `marketingEvent` is not fetched: it needs `read_marketing_events`, and UTM plus tactic
  are enough for these channels.
- "Search", "organic", "CPC" and "social" in the owner's request are roll-ups of these
  channels; paid and organic stay apart.

### 3. Each service records migrations in its own table
`shop_platform/db` gains `MigrateTable`/`RollbackTable(ctx, conn, fs, table)`:
- the table name is validated and quoted; `Migrate`/`Rollback` keep the default
  `schema_migrations`;
- each run holds a session advisory lock keyed on the table, so concurrent migrators of
  one service are serialized.

`shop_ingestor` uses `shop_ingestor_schema_migrations`, `shop_analytics` uses
`shop_analytics_schema_migrations`. Product Portfolio keeps its own schema and table.
Neither service had been deployed, so no existing bookkeeping needed moving.

### 4. The ingestor signs in as its own Shopify app
- **Secret:** `commerce-intel/shopify/<tenant>/ingestor`, JSON
  `{"client_id": "...", "client_secret": "..."}`, populated by the owner out of band.
  Terraform manages the secret's shell (eks-prod
  `workloads/commerce-intel/secrets/shopify_devmoto_ingestor`, imported 2026-12-28)
  and never its value. The ingestor's Pod Identity role reads this secret instead of
  `commerce-intel/shopify/devmoto`.
- **Token:** client credentials grant (`POST https://<shop>/admin/oauth/access_token`).
  The token is cached, renewed 10 minutes before `expires_in`, and replaced once after a
  401.
- **Scopes are checked on every exchange:** `read_orders` and `read_products` (the
  variant and product IDs on lines; amendment below) are required and any `write_`
  scope is refused, so the read-only rule (never write to Shopify) is enforced against
  the app's real grant.
- **Fail fast:** both the ingestor and the reconciler exchange a token at start-up and
  exit on failure, naming the missing scope. Secret values never appear in errors or
  logs.
- **Webhook HMAC** (the HTTP receiver) uses the client secret, which is what Shopify
  signs app webhooks with. The EventBridge path (ADR-0014) needs no HMAC.

## Alternatives considered
- **Add `read_orders` to Product Portfolio's app**: rejected. It would give the catalog
  service order and customer access, and couple two services' credentials and grants.
- **Product Portfolio syncs orders itself**: rejected (its ADR 0011, J2). The ingestor
  already owns orders, idempotency, the raw archive and reconciliation.
- **First-visit or multi-touch attribution**: rejected for now (J3). Last visit is what
  Shopify reports directly; the stored version allows a change later.
- **A long-lived admin API token**: rejected. The owner's Shopify apps come with a client ID and
  secret, and short-lived tokens limit the damage of a leak.
- **Per-service Postgres schemas for the ingestor and analytics**: deferred. A table per
  service fixes the collision with no data move; schemas can follow with dedicated DB
  roles.

## Consequences
- **Owner, in Shopify:** the ingestor app needs `read_orders`, `read_products`, Level 1
  protected customer data access (orders and journey data; no Level 2 fields) and
  `read_all_orders` (otherwise history is limited to the last 60 days).
- Shopify's journey data is partial (no session cookie means no visit), so `unknown` will
  be a real share of orders and is reported as such.
- `shop_product_portfolio` reads `orders` and `order_line_items` read-only once the
  ingestor is deployed. That needs a DB grant and its own ADR 0011 amendment.
- Deployment: done 2026-12-29 for the reconciler (amendment below). The webhook
  receiver comes after, with webhooks registered then.
- The old `commerce-intel/shopify/devmoto` secret unit is no longer read by anything; it
  can be removed once the ingestor is verified.

## Amendment 2026-12-29: deployed
**Deployment.**
- The reconciler runs as CronJob `shop-ingestor-reconcile` in `commerce-intel`, every 30
  minutes (eks-prod-gitops#41). Its init container runs the migrations.
- It reads the RDS credentials (`commerce-intel/db-credentials`, `DATABASE_SECRET_ID`)
  and the app's credentials through Pod Identity. No Secret is in Git.
- Egress is limited by a CiliumNetworkPolicy to DNS, Postgres, the Pod Identity agent,
  Secrets Manager and the shop's domain.
- Releases come from shop_ingestor's `release` job (arm64, OIDC role
  `github-shop-ingestor-ecr-push`, eks-prod#53). First image `v20261229-34b2771d8e5f`.

**Gaps found and fixed before it could run** (shop_ingestor#45):
- No password could come from Secrets Manager.
- Nothing created the tenant row that `orders` references. `RegisterTenant` now records
  the tenant and its shop domain if absent, and never changes existing rows.
- The reconciler required Redpanda without using it.
- One Shopify throttle failed the whole run. `THROTTLED` and 429 are now waited out.

**Backfill.**
- Migration 0008 adds `shopify_stores.backfilled_at`. Until it is set, each run fetches
  the whole history, and it is set only after a run with no failed order. No one-off Job
  is needed: under Flux `wait: true` a long Job would have held the Kustomization past
  its timeout and failed `eks-lifecycle up`.
- First run (2026-12-29): **3,778 orders, 0 failed**, 4m38s.

**Shopify setup, as it actually went.** Each failure stopped at start-up or on the first
query:
1. The app must be installed on the store.
2. Level 1 protected customer data must be requested. Without it Shopify answers "not
   approved to access the Order object".
3. The line query needs **`read_products`** for variant and product IDs. It is now a
   required scope (shop_ingestor#46).
4. After releasing an app version with new scopes, the store must approve them
   ("Update data access"). Until then tokens carry the old scopes.

Level 2 fields (names, emails, phones, addresses) are not requested. Bringing customer
data in later is its own ADR: `read_customers`, Level 2 fields, where personal data
lives, retention, and Shopify's mandatory privacy webhooks.

**Consumers.** shop_product_portfolio reads `orders` and `order_line_items` read-only
for its item pages (its ADR 0011 step 4).
