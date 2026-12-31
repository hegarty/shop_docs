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
| Secret `commerce-intel/google-ads/devmoto` | **managed** (2026-12-31) | Imported into `secrets/google_ads_devmoto` (eks-prod#55); retained (eks-lifecycle#33); one version, value not read |
| ECR `commerce-intel/shop-advertising` | **done** (2026-12-31) | eks-prod#55; retained |
| Push role `github-shop-advertising-ecr-push` | **done** (2026-12-31) | Trusts `main` of shop_advertising only. Until GitHub Pro rulesets exist, any push to `main` can use it |
| Pod Identity role `eks-prod-shop-advertising` + association for SA `shop-advertising` | **done** (2026-12-31) | Only `GetSecretValue` on the Google Ads secret (checked by eks-prod with `simulate-principal-policy`); retained |
| Repository `hegarty/shop_advertising` | **created, private, empty** (2026-12-30) | No rulesets until GitHub Pro (owner, 2026-12-31); no pushes until `plan`/`apply`/`verify` pass |
| Advertising service code | not started | ROADMAP §0 |

## Next
GitHub Pro → governance on shop_advertising; then the MVP build (`check` first); campaign spec approval before `launch`.
