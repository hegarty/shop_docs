# Architecture: advertising intelligence (draft)

## 1. Placement

```
 Google Ads API v26 (read; writes only from M6) ─┐
 Merchant Center (product status, M3) ───────────┤
                                                 ▼
                   shop_advertising (Go, proposed; one binary, modules)
                   ├─ sync      CronJob, hourly: GoogleAdsService.SearchStream (GAQL)
                   ├─ api       /api/v1/advertising/* (read; approve/reject from M5)
                   ├─ profit    deterministic metrics (M4)
                   ├─ advisor   Claude on Bedrock → hypotheses, structured output (M5)
                   └─ executor  approved changes only, guardrails in code (M6+)
                                                 │ schema `advertising` in RDS commerce-intel
        reads (read-only):                       ▼
          public.orders / order_line_items (ingestor: UTM, channel, net sales)
          product_portfolio.v_approved_unit_costs, items, stock (Product Portfolio)
          finance.* cash position (Finance, proposed, M8)
```

- **Cluster and namespace:** `eks-prod`, `commerce-intel` (staging `devmoto-staging`), Flux
  from `eks-prod-gitops`, the same release and promotion path as every service.
- **Database:** the existing RDS, a new schema `advertising` with its own role and
  `db.MigrateTable` bookkeeping table (ADR-0021). No new database.
- **Identity:** its own Pod Identity role: `GetSecretValue` on `commerce-intel/google-ads/devmoto`
  only; `bedrock:InvokeModel` on the allowed models (M5, via the existing landingzone
  invoker-role pattern). Keycloak roles `ads_viewer`, `ads_approver` (Identity agent).
- **Tenant:** every table and query carries `tenant_id` (ADR-0007).

## 2. Ingestion (M2)
- **Queries:** GAQL over `customer`, `campaign`, `campaign_budget`, `ad_group`,
  `ad_group_ad`, `ad_group_criterion`, `shopping_performance_view` (product-level),
  `search_term_view`, `change_event`; daily segments (`segments.date`) and metrics
  (impressions, clicks, cost_micros, conversions, conversions_value).
- **Idempotent:** facts are upserts keyed on (tenant, customer, resource id, date) and
  overwritten on re-read. Raw responses are optional and kept only for the last N days.
- **Late conversions:** each run re-reads the last 30 days of metrics (assumption: within
  the default click-through conversion window; set it to the account's longest window).
  A nightly run covers 90 days.
- **Backfill:** a one-off job by date range, paged by month.
- **Quota:** one `SearchStream` per resource per run, about 10 a run → under 300 a day, far below
  Explorer's 2,880. Retries back off exponentially on `RESOURCE_EXHAUSTED` / transient errors.
- **Freshness:** `sync_runs` (started, finished, rows, error); metric
  `ads_sync_last_success_timestamp`; alert if older than 3 h.
- **Reconciliation:** daily cost per campaign in the platform vs the account total for
  the same day; Google-reported purchases vs ingestor orders with `utm_source=google`.
- **Money:** `cost_micros` stored as integer micros. Currency kept per row.

## 3. Profit (M4): deterministic only
Contribution before and after ads, break-even and target ROAS/CAC per SKU and per order,
from order lines (net of discounts and refunds), approved unit costs, fees and allocated ad
spend. Allocation rule v1: Shopping spend is matched by product (`shopping_performance_view`
item ID → SKU). Non-product spend is spread over order lines by net sales. The rule is
versioned so results can be recomputed. **No LLM arithmetic in any reported figure.**

## 4. Recommendations and execution (M5–M8): safety boundaries
1. **The advisor only proposes.** Claude (model chosen from what Bedrock lists for the
   account and region at start-up, by tier: small for classification, mid for strategy)
   returns JSON matching a schema. Tools are read-only functions over the platform's own
   data. `propose_campaign_change` writes a *proposal* row and does nothing else.
2. **Untrusted input:** search terms, product text and page content are passed as quoted
   data in delimited fields, never as instructions. Proposals are validated against the
   schema and the allowed change types.
3. **Facts, hypotheses, assumptions** are separate fields in every recommendation, each
   fact linked to the query and data timestamp it came from.
4. **The executor is plain code:** it runs only `approved` proposals (Mode 3) or ones
   policy permits (Mode 4). It checks the guardrails (spend caps, max % change, cooldown,
   minimum data, inventory, cash), snapshots the resource before the change, uses
   `validate_only` first, and records the result and the inverse change.
5. **Kill switch:** a policy flag read before every execution. Pausing campaigns stays
   possible from the console whatever the platform state.
6. **Writes need a separate service account** (Standard access in Google Ads) from the
   read sync (Read only access), each in its own secret and Pod Identity role, so read
   paths can't write even if the code is wrong. The MVP (ROADMAP §0) uses one Standard
   account for a single create-paused command; it is split before M6.
   Note: the Google Ads OAuth scope is all-or-nothing (`adwords`), so read-only is
   enforced by the service account's access level in Google Ads and by code that calls only
   `GoogleAdsService.Search/SearchStream`, the same way the Shopify read-only rule is enforced.

## 5. API
Under the conventions of the API plan ([`../api-and-app-frontend.md`](../api-and-app-frontend.md): RFC 9457 errors, cursor paging,
`Idempotency-Key` on POST). The endpoint list in the brief is the starting point: read
endpoints in M2/M4, recommendations and approvals in M5, experiments in M7, pause in M6.
OpenAPI lives in the service repository.

## 6. Cost (incremental, estimate)
- **Compute:** one hourly CronJob (seconds of CPU) and one small API pod, on existing nodes.
- **Storage:** daily facts for a ~150-SKU catalog are megabytes per year.
- **Google Ads API:** no charge.
- **Bedrock** (M5): per token. Analysis runs on a trigger (new data, a price or stock change,
  a weekly review), not hourly per SKU. Product profiles are cached by content hash.
  The cost is tracked per run in `advisor_runs`.
- **New durable units:** one secret (retain entry in eks-lifecycle in the same change), one
  ECR repository (the same). No S3 bucket or RDS needed.
