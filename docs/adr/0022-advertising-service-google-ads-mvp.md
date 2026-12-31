# ADR-0022: Advertising service, Google Ads MVP (create paused, read reports)

## Status
**Accepted (2026-12-30)** by the owner. Plan:
[`plans/advertising-intelligence/`](../plans/advertising-intelligence/README.md) (ROADMAP §0).

| Change | Repo and PR | State |
|---|---|---|
| Cloud project `devmoto-ads`, service account `devmoto-ads-mvp` (Standard access in Google Ads), Explorer granted | owner, consoles | done 2026-12-30 |
| Secret `commerce-intel/google-ads/devmoto`, created by hand with its value | owner | done 2026-12-30 |
| Import the secret into a unit (`secrets/google_ads_devmoto`) | eks-prod#55 | applied 2026-12-31 |
| Repository `shop_advertising` (private) | created 2026-12-30 with `github-security-controller repo create`; empty | done |
| Governance: initial commit, then `plan`/`apply`/`verify` | github_policy-as-code | blocked until GitHub Pro (owner, planned 2026-12-31): rulesets on private repos return 403 on Free |
| ECR `commerce-intel/shop-advertising`, push role `github-shop-advertising-ecr-push`, Pod Identity role `eks-prod-shop-advertising` (only `GetSecretValue` on that secret) | eks-prod#55 | applied 2026-12-31 |
| Retain entries for all four units (first retained `pod_identity` unit) | eks-lifecycle#33 | merged 2026-12-31 |
| Add `ecr/shop-advertising` to the gitops image check and promote roles | eks-prod | to do, after the first image |
| MVP: `check`, `launch`, `report` | shop_advertising | to do |
| Launch Job and report CronJob | eks-prod-gitops | to do |

## Context
The owner wants the first Google Ads campaign (foot pegs, Standard Shopping) launched from
`eks-prod` through the Google Ads API, and reporting to follow. No Google integration
exists on the platform. In 2026 Google retired developer tokens (2026-09-09): API access
levels belong to the Google Cloud project (Explorer: 2,880 operations a day on production
accounts; Keyword Planner needs Basic). Google recommends a service account, added as a
user in Google Ads, for an app managing accounts it already has access to.

## Decision
1. **A new private Go service `shop_advertising`** owns the Google Ads integration and schema
   `advertising` in the existing RDS (when it stores data, from M2). Not in shop_ingestor:
   different upstream, credentials, quotas and write risk. Private because ad spend,
   budgets and margins are business-sensitive.
2. **Auth:** the service account `devmoto-ads-mvp`. Its JSON key is in Secrets Manager
   `commerce-intel/google-ads/devmoto`, read at runtime through the service's own Pod
   Identity role (`GetSecretValue` on that ARN only). No developer token is sent. Target
   (before M6): Workload Identity Federation from that role, and the key is deleted.
3. **Client:** Google Ads API **v26** REST, with `golang.org/x/oauth2/google`. Version is
   configuration, upgraded before each sunset.
4. **MVP commands:**
   - `check` reads only.
   - `launch` creates the budget, the Standard Shopping campaign, the ad group, the
     listing groups, the URL suffix and the negative list from a spec in the private
     repository. It runs `validateOnly` first, applies only with `--apply`, and creates the
     campaign **PAUSED**. It refuses a duplicate name or a budget above the spec's cap.
   - `report` reads metrics.
   No update or remove operations exist in the MVP. A test fails if any other mutate
   service is called.
5. **Approval:** the launch Job reaches the cluster only through an eks-prod-gitops PR. The
   owner merging it is the approval of that spec and budget. **Enabling the campaign
   (spend) is done by the owner in the console.** No code path enables spend.
6. **Tenant:** the spec and every future row carry `tenant_id` (ADR-0007).

## Consequences
- The MVP service account has Standard (write) access to the Ads account. Until M6 splits
  reading and writing into two accounts, the safety rests on the code allowing only
  create-paused operations, and on the key being readable only by this service's role.
- Never writes to Shopify. Google Ads is the first external system the platform may write to,
  only as above.
- New durable units: one secret (imported), one ECR repository, one push role, one Pod
  Identity role. Each gets its eks-lifecycle retain entry in the same change.
- Cost: no API charge. One short Job and one hourly CronJob on existing nodes.
