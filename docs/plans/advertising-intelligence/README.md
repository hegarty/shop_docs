# Plan: DevMoto advertising intelligence

**Status:** draft for the owner's review (2026-12-30). Nothing here is decided until the
owner approves it. Durable decisions become platform ADRs ([ROADMAP.md](ROADMAP.md) §3).
**Role:** Platform Documentation Agent. It writes the plan and the console runbook only.
The code goes to a new Advertising agent (proposed here) and to the agents that own each
existing piece ([`agent-topology.md`](../../agent-topology.md)).
**Read against:** `main` on 2026-12-30 of shop_docs, shop_ingestor (attribution in
`internal/normalize/detail.go`), shop_product_portfolio (items, approved costs, margin)
and the draft financial plan (branch `docs/financial-intelligence-plan`, not merged).
Google facts were checked on Google's documentation on 2026-12-30 and are cited where used.

## Documents

| Document | What |
|---|---|
| [CAMPAIGN_PROPOSAL.md](CAMPAIGN_PROPOSAL.md) | **Today:** the foot peg pilot campaign, for approval (§8 checklist) |
| [RUNBOOK.md](RUNBOOK.md) | **Today:** pre-launch checks, console launch, monitoring, emergency stop, API access steps |
| [ARCHITECTURE.md](ARCHITECTURE.md) | Where the service sits, what it reuses, safety boundaries |
| [ROADMAP.md](ROADMAP.md) | Milestones M1–M8 and the prioritized backlog |
| [IMPLEMENTATION_STATUS.md](IMPLEMENTATION_STATUS.md) | What is done, checked or blocked |
| [CHANGELOG.md](CHANGELOG.md) | Changes to this plan |

## Summary
- **Today's campaign goes through the Google Ads console, run by the owner.** The platform
  has no Google Ads or Merchant Center access (no credentials, no Cloud project, no code),
  and API access needs a Google Cloud project with an approved access level. That
  shouldn't hold up the launch. Proposal: one **Standard Shopping** campaign for approved,
  in-stock, costed foot pegs, Manual CPC or Maximize clicks with a cap, US, a budget the
  owner chooses. Not Performance Max: it needs conversion data the account may not have,
  and its signals don't restrict where ads run.
- **Tracking joins to the platform from day one without the API.** A Final URL suffix puts
  the Google campaign ID in `utm_campaign`. The ingestor already stores last-visit UTM fields
  and classifies Google CPC as `paid_search` on every order.
- **Then a read-only Google Ads ingestion service** (M2) in the existing cluster and RDS:
  hourly reporting into its own schema, with a re-read window for late conversions. No new
  database, no new cluster resources beyond a CronJob, a secret and a Pod Identity role.
- **Then profit, not ROAS** (M3–M4): contribution after advertising per SKU, computed in
  deterministic code from Product Portfolio's approved costs and the ingestor's order lines.
- **Then recommendations, approval and bounded automation** (M5–M8). Claude on Bedrock
  writes hypotheses. Code checks them against data and enforces budgets. The owner approves
  each change, and autonomy comes only after the owner authorizes it.

## Blockers (external) and how to clear them

| Blocker | Clears it | Blocks |
|---|---|---|
| No Google Cloud project with Google Ads API access | Owner: [RUNBOOK.md](RUNBOOK.md) §5.1 (Explorer, usually automatic) | M2 (not today's launch) |
| Keyword Planner via API needs **Basic** access, which needs **brand verification** | Owner: RUNBOOK §5.2 | M3 keyword validation (console Keyword Planner works meanwhile) |
| No service account or credential | Owner: RUNBOOK §5.3–5.4, into Secrets Manager | M2 |
| Account state unknown to agents: existing campaigns, conversion actions, feed health | Owner: RUNBOOK §1, results in IMPLEMENTATION_STATUS | Launch approval |

## Decisions for the owner

| # | Decision | Recommendation |
|---|---|---|
| D1 | Approve the pilot campaign (CAMPAIGN_PROPOSAL §8) | Standard Shopping, foot pegs only |
| D2 | Budget | Owner's figure; record "approved on <date>" only |
| D3 | Repository for the Advertising service | New private `shop_advertising` (ad spend and margins are business-sensitive). Not inside the ingestor: different upstream, credentials and failure modes |
| D4 | Auth method | **Service account** added as a user in Google Ads (Google's recommendation). MVP: JSON key in Secrets Manager. Target: Workload Identity Federation from the Pod Identity role, no long-lived key |
| D5 | Collective products in ads | Not in the pilot; after M4 shows their margin |
| D6 | When to move to Performance Max or Target ROAS | M7 experiment, after ≈ 30 tracked purchases and verified tracking |

## Business context the design depends on
- Shopify is the system of record and is never written to. Google Ads is the second
  external system. **Writes to Google Ads are allowed only from M6, only for approved
  changes, and only through the deterministic executor** ([ARCHITECTURE.md](ARCHITECTURE.md) §4).
- Owned stock and Shopify Collective products have different margins and stock risk. The
  data model keeps the distinction from M4.
- No store data, budgets, margins or campaign figures in this public repository.
