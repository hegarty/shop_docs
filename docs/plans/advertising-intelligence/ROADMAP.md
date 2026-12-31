# Roadmap and backlog: advertising intelligence (draft)

Each milestone is useful on its own and ends with: what was delivered, how it was
verified (the service's `make ci`, live checks), and the next step, recorded in its
`SESSION.md` and in [IMPLEMENTATION_STATUS.md](IMPLEMENTATION_STATUS.md).

## 0. MVP: launch the pilot from eks-prod

The owner asked (2026-12-30) to launch the campaign through the API from the cluster
rather than the console. The smallest version that does that safely:

- **Repository:** `shop_advertising` (private, Go). Added to `github_policy-as-code` first.
- **Client:** the Google Ads **REST** interface (`https://googleads.googleapis.com/v26/...`)
  with `golang.org/x/oauth2/google` for service-account tokens. Google publishes no
  official Go client library; REST avoids a third-party gRPC wrapper.
- **One binary, three commands:**
  1. `check`: reads the customer, conversion actions, the Merchant Center link, existing
     campaigns and product status (GAQL `searchStream`). It prints a report and writes nothing.
  2. `launch --spec campaign.yaml`: builds the budget, Standard Shopping campaign
     (`status: PAUSED`), ad group, listing-group tree (approved item IDs, everything else
     excluded), the Final URL suffix and the shared negative list from a spec file in the
     private repository. It runs everything first with **`validateOnly: true`**, then for real
     only with `--apply`. It refuses if a campaign with the same name exists. **The campaign is
     created paused.**
  3. `report`: yesterday and today's metrics per campaign and product.
- **Runs as:** a Kubernetes `Job` (launch) and `CronJob` (report, hourly) in
  `commerce-intel`, image from the usual release job, Pod Identity role reading
  `commerce-intel/google-ads/devmoto` only. **The launch Job is added to eks-prod-gitops
  by a PR, and merging it is the owner's approval** of that spec and budget.
- **Enabling spend:** the owner sets the campaign to *Enabled* in the console after
  checking it, or approves a later `enable` command. No code path enables spend on its own.
- **Guardrails in code:** a daily budget above the spec's `max_daily_budget` is refused;
  only the create operations above are allowed (no update or remove); every request and response
  is logged without credentials.
- **Acceptance:** `validateOnly` passes against the live account; the paused campaign
  appears in the console with the right products, budget, locations and suffix; `report`
  returns rows after the first day; `make ci` green; a test fails if any other mutate
  service is called.
- **Hand-offs:** Governance (repo), Infrastructure (secret, role, ECR, retain entries),
  Deployment (Job, CronJob), Identity (none for the MVP: no UI).

## 1. Milestones

| M | Delivers | Owner of the work | Depends on | Acceptance | Value |
|---|---|---|---|---|---|
| **M1** Launch (today) | One approved Standard Shopping campaign, tracking checked, UTM suffix | Owner (console), this plan | RUNBOOK §1 | Brief §5.5: campaign enabled with an approved budget; eligibility issues listed; tracking checked; monitoring in place; API status recorded | Real data starts accruing |
| **M2** Read-only ingestion | `shop_advertising` sync: campaigns, budgets, ad groups, product and search-term metrics, change history, hourly, 30-day re-read | Advertising agent; Infrastructure (secret, role, ECR + retain); Deployment; Governance (repo) | Explorer access, service-account secret | Backfill matches the console's totals by day and campaign (to the cent); freshness alert fires in staging; `make ci` green | Data without opening the console |
| **M3** Product profiles | Versioned profile per SKU: fitment, intent, keyword hypotheses (Bedrock), validated with Keyword Planner metrics; Merchant Center status | Advertising agent | M2; **Basic** access for keyword metrics | Every keyword marked validated / no data / rejected with the metric date; no profile claims a volume the API didn't return | Which products are worth advertising |
| **M4** Profitability | Contribution before/after ads, break-even and target ROAS/CAC per SKU and order, allocation rule v1 | Advertising agent; Product Portfolio (cost view, fees) | M2, approved costs | Golden tests on worked examples (multi-product order, discount, refund); figures match a hand calculation | Profit, not ROAS |
| **M5** Advisory | Recommendations with evidence, facts / hypotheses / assumptions, approve/reject API and UI | Advertising agent; Identity (`ads_approver`); API/front end | M4 | Prompt-injection tests over search terms; every recommendation cites data timestamps; no execution path exists | The owner reviews ranked opportunities |
| **M6** Approved execution | Executor for approved changes: negatives, pause, budget, bid changes; snapshots, `validate_only`, rollback | Advertising agent; Infrastructure (write secret/role) | M5; owner approves enabling writes | Each change audited with before/after; guardrail tests; kill switch tested in staging | Faster, traceable changes |
| **M7** Experiments | Experiment records; Google Ads native experiments where available (e.g. PMax vs Shopping, tROAS) | Advertising agent | M6, enough conversions | Pre-registered hypothesis, budget, duration and stop rule; no result reported below the minimum data | Does AI add value beyond Google's optimization? |
| **M8** Inventory and cash aware; bounded autonomy | Stock and PO-aware rules; cash checks (Finance); Mode 4 within policy | Advertising, Finance, Product Portfolio (POs) | M7 evidence, Finance plan; **explicit owner authorization** | Policies enforced in code with tests; monthly cap never exceeded in simulation | Hands-off routine optimization |

## 2. Backlog (prioritized, next 10)

| # | Task | Depends on | Acceptance | Risk |
|---|---|---|---|---|
| 1 | Owner runs RUNBOOK §1, approves CAMPAIGN_PROPOSAL §8, launches | none | Campaign ID recorded | Duplicate purchase tracking inflates results → §1.3 |
| 2 | Owner: Cloud project, Explorer, brand verification started, service account and secret | none | IMPLEMENTATION_STATUS rows done | Brand verification time unknown |
| 3 | Platform ADR: advertising service, read-only first, write boundary | D3, D4 | ADR accepted | |
| 4 | Governance: add `shop_advertising` before its first PR | 3 | Branch protection verified | |
| 5 | Infrastructure: secret + Pod Identity role + ECR, retain entries | 3 | `eks-lifecycle plan` shows retain | Forgotten retain → secret destroyed on `down` |
| 6 | Advertising: GAQL client v26, `SearchStream` only, code test that refuses mutate services | 4 | Unit tests; a test that fails on any mutate call | |
| 7 | Advertising: schema `advertising`, upserts, 30-day re-read, backfill | 6 | Matches console on staging | Late conversion revisions |
| 8 | Deployment: CronJob in staging then production | 5, 7 | Postdeploy: one successful run; freshness metric | |
| 9 | Ingestor: confirm `utm_campaign` values from the suffix land as expected | 1 | A paid order shows the campaign ID | UTM missing on some sessions |
| 10 | Read API `/api/v1/advertising/{campaigns,performance,spend}` | 7 | OpenAPI + tests | |

## 3. ADRs to write
1. Advertising intelligence service: placement, schema, read-only first (M2).
2. Ad-spend allocation and profit metrics, versioned rule (M4).
3. LLM advisory boundary: tools, untrusted input, facts vs hypotheses (M5).
4. Google Ads write path, guardrails and kill switch (M6).
