# Implementation status: advertising intelligence

Record pass / fail / blocked and dates only. No figures, budgets or store data (public repository).

## 2026-12-30
| Item | Status | Note |
|---|---|---|
| Existing Google Ads integration on the platform | **none found** | Searched every shop_* repo, eks-prod and the docs. Only the ingestor's UTM attribution (`paid_search`) exists |
| Google or ads secrets in Secrets Manager | **unknown** | The documentation session had no AWS credentials |
| Google Ads account, campaigns, conversion actions, Merchant Center, feed | **unknown to agents** | Owner: RUNBOOK §1 |
| Campaign proposal | drafted | CAMPAIGN_PROPOSAL.md, waiting for approval |
| Campaign launched | not yet | |
| Purchase tracking checked (single primary action, Tag Assistant) | not yet | |
| Explorer access | **granted** (owner, 2026-12-30) | |
| Brand verification / Basic access | not yet | Needed for Keyword Planner via API |
| Cloud project `devmoto-ads` | **done** (owner, 2026-12-30) | |
| Service account `devmoto-ads-mvp`, added in Google Ads with Standard access | **done** (owner, 2026-12-30) | Google Ads warns it is outside the account's allowed domains. Access still works; add the domain in Admin → Security → Allowed domains to clear it |
| JSON key in secret | **done** (owner, 2026-12-30) | Checked by describe only (value not read): one current version |
| Secret `commerce-intel/google-ads/devmoto` | **exists, unmanaged** | Created by hand 2026-12-30; no tags; not in eks-prod or the retain list. Import into a unit + retain entry (ADR-0022) |
| Pod Identity role, ECR, push role | not yet | Infrastructure agent (eks-prod) |
| Repository `hegarty/shop_advertising` | **created, private, empty** (2026-12-30) | No rulesets until GitHub Pro (owner, 2026-12-31); no pushes until `plan`/`apply`/`verify` pass |
| Advertising service code | not started | ROADMAP §0 |

## Next
ADR-0022 accepted 2026-12-30; the hand-offs in its table.
