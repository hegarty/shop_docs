# Runbook: advertising (Phase 1, console)

Who runs it: **the owner**, in the Google Ads, Merchant Center and Shopify admin consoles.
Agents have no access to these accounts. Results of each check go in
[IMPLEMENTATION_STATUS.md](IMPLEMENTATION_STATUS.md) as pass / fail / blocked, with no store
figures (this repository is public).

## 1. Pre-launch checks (about 30–60 minutes)

### 1.1 Accounts and existing campaigns
1. In Google Ads, note the customer ID, currency and time zone (Admin → Account settings).
   **Currency and time zone can't be changed later.**
2. Campaigns → *All campaigns*, including paused and removed. Note any campaign that is
   **enabled**, especially an existing Shopping or Performance Max campaign. **Don't change
   or pause one without deciding it explicitly.** If a PMax campaign covers foot pegs,
   it takes priority over Standard Shopping for the same products. Either exclude foot
   pegs from it or accept that the pilot won't get clean data. That is an owner decision.
3. Billing → a payment method is set up and active.
4. Is there a manager (MCC) account? Note yes or no. It isn't required for the console or the API.

### 1.2 Merchant Center and feed
1. In Shopify admin, open the **Google & YouTube** app: it shows the linked Merchant Center and
   Google Ads account and "Product sync" status.
2. Merchant Center → Products: count approved / limited / not approved for the foot peg
   products. Open each issue ("Missing GTIN", "Mismatched price", "Image too small", …).
3. Fix feed issues **in Shopify** (title, GTIN/MPN, images, price); the app resyncs.
4. Merchant Center → Settings: shipping and return policy set for the US; business info
   and website verified and claimed.

### 1.3 Purchase conversion tracking (most important)
1. Google Ads → Goals → Conversions → Summary. Note **every** purchase action and its source
   (Google & YouTube app / Google tag / GA4 import / manual). Exactly **one** should be
   *Primary*. Any others become *Secondary*, or the same purchase is counted twice.
2. Look for a duplicate source: legacy `gtag`/AW- snippets in the theme, a custom pixel
   in Shopify (Settings → Customer events), GA4 purchase imports also set as primary.
   Google's guide: [avoid duplicated tracking events](https://support.google.com/merchants/answer/15458661).
3. Status of the primary action must be *Recording conversions* or *No recent conversions*,
   not *Inactive* / *Unverified*.
4. Use the value: "Use different values for each conversion" (transaction value), and
   count **One** per click for purchases.
5. Test with [Tag Assistant](https://tagassistant.google.com/) on the storefront through
   checkout. One purchase must show one purchase event per conversion ID. If a test order
   is placed, refund it, and note that it shows in the platform's orders.
6. Enhanced conversions: on if the app offers it (it's set in the app, not in code).

### 1.4 Product selection
For each candidate foot peg SKU, in the operator app (`app.devmoto.us`) item page: stock,
units sold, approved unit cost, gross margin; in Merchant Center: approval. Apply the
rules in [CAMPAIGN_PROPOSAL.md](CAMPAIGN_PROPOSAL.md) §3. Keep the list in the console.

## 2. Launch Standard Shopping in the console

After the owner approves [CAMPAIGN_PROPOSAL.md](CAMPAIGN_PROPOSAL.md) §8. The console
changes its layout often; the names below were current in Google Help on 2026-12-30.

1. Campaigns → **+ New campaign** → objective **Sales** → type **Shopping** → select the
   Merchant Center account → country of sale → **Standard Shopping campaign** (not
   Performance Max; the console suggests PMax by default).
2. Name: `DM | Shopping | PEG | US | 2026-12`.
3. Bidding: **Manual CPC** (Enhanced CPC unticked, if shown) or **Maximize clicks** with *Set a
   maximum cost per click bid limit*, as approved.
4. Budget: the approved **average daily budget**.
5. Campaign priority: Low. Networks: untick *Search partners* and *Display*.
6. Locations: approved countries; under *Location options* choose **Presence**.
7. Ad group type **Product Shopping**, name `PEG | All`, default bid as approved.
8. **Before saving or enabling:** Ad group → Product groups → subdivide *All products* by
   **Item ID**, add the approved SKUs, and set **All else = Excluded**. Check the product
   group count matches the approved list.
9. Campaign settings → *Campaign URL options* → **Final URL suffix** from
   [CAMPAIGN_PROPOSAL.md](CAMPAIGN_PROPOSAL.md) §5. Confirm auto-tagging is on
   (Admin → Account settings).
10. Shared library → Negative keyword lists → create `DM negatives` (§6 of the proposal)
    → apply to the campaign.
11. **Enable** the campaign only now. Status may read *Eligible (Limited)* or *Under review*
    for up to a business day; that's normal.
12. Record in [IMPLEMENTATION_STATUS.md](IMPLEMENTATION_STATUS.md): date, campaign ID,
    "budget approved by owner on <date>" (the figure itself stays out of the public repo).

## 3. Daily and weekly monitoring (until the API ingestion exists)

| When | Where | Check | Action if bad |
|---|---|---|---|
| Day 1 | Campaign status, Merchant Center | Eligible; products approved | Fix feed in Shopify |
| Daily, week 1 | Campaigns | Spend vs approved budget (≤ 2× on any day is normal) | Pause if above plan |
| Days 3, 7, 14 | Insights and reports → **Search terms** | Irrelevant terms | Add to `DM negatives` |
| Weekly | Products report (Products tab) | SKUs with clicks and no sales; out-of-stock SKUs | Exclude the SKU from the product group |
| Weekly | Conversions vs platform orders where channel is `paid_search` and the UTM source is google | Counts within ~±20 % (the threshold is an assumption) | Investigate duplication or missing tags (§1.3) |

## 4. Emergency stop
Google Ads → Campaigns → tick the campaign → **Pause**. Pausing takes effect within
minutes and is fully reversible. Spend already accrued is billed.

## 5. API access for DevMoto (owner)

Checked on Google's documentation on 2026-12-30: [developer token](https://developers.google.com/google-ads/api/docs/api-policy/developer-token),
[access levels](https://developers.google.com/google-ads/api/docs/api-policy/access-levels),
[service accounts](https://developers.google.com/google-ads/api/docs/oauth/service-accounts),
[brand verification](https://developers.google.com/google-ads/api/docs/api-policy/brand-verification),
[call structure](https://developers.google.com/google-ads/api/docs/concepts/call-structure).

**What changed in 2026:** developer tokens were retired on 2026-09-09 (still accepted in
headers but ignored; don't send one). Access levels belong to the Google Cloud project.
A manager (MCC) account isn't needed for one account. Requests carry only
`Authorization: Bearer <access token>` (plus `login-customer-id` only when acting through
a manager account). **Google recommends a service account** for an app that manages
accounts you already have access to. The single-user OAuth flow needs a passkey and breaks
if that user leaves.

| Level | Production limit | How |
|---|---|---|
| Test | test accounts only | automatic when the API is enabled |
| **Explorer** | 2,880 operations/day | apply; automated review, approved in most cases |
| **Basic** | 15,000 operations/day | brand verification first, then apply; usually approved within minutes |
| Standard | unlimited | manual audit, ~10 business days. Not needed |

Explorer can't call Keyword Planner, audience/reach planning, billing, user-management
or account-linking services. Campaign, budget, ad group and product-group services aren't
on its restricted list, so creating a campaign at Explorer should work. That is an inference from
the list, not a statement by Google, and it is checked by the MVP's `validate_only` run.

### 5.1 Google Cloud project (≈ 15 minutes)
1. [console.cloud.google.com](https://console.cloud.google.com) → New project → name
   `devmoto-ads` (under the organization if DevMoto's Google Workspace has one). No billing
   account needed for the Google Ads API.
2. Enable the API:
   `console.cloud.google.com/flows/enableapi?apiid=googleads.googleapis.com` (gives Test).
3. **Google Ads API → Overview** (`console.cloud.google.com/google/ads-apis/overview`) →
   *Upgrade access level* → next level **Explorer** → *Apply for access*. Note the result.

### 5.2 Brand verification, then Basic (≈ 30 minutes, needed for keyword data)
1. APIs & Services → **OAuth consent screen** → *Get started*. App name `DevMoto Ads`,
   support email, the devmoto.us domain, privacy policy URL.
2. Audience: user type **External** (choose *Make external* if it shows Internal),
   publishing status **In production** (*Publish app* → Confirm).
3. Branding → fill in, Save → **Verify branding** (automated, minutes) → **Publish
   branding** within 7 days.
4. Back on the Ads API overview → apply for **Basic**. Pending Basic applications from
   before 2026-09-09 were closed; resubmit if one existed.

### 5.3 Service account (the credential the platform uses)
1. IAM & Admin → Service accounts → Create: `devmoto-ads-mvp`. Grant it **no** Cloud IAM
   roles: it needs none for the Ads API.
2. Google Ads (signed in as an administrator) → **Admin → Access and security → Users →
   + → the service account's email** → access level:
   - **Standard** if the MVP should create the campaign (writes);
   - **Read only** if only reporting.
   "Email only" isn't supported for service accounts. If multi-party approval is on, a
   second admin must approve the addition.
3. Credential for the cluster, two options:
   - **MVP: a JSON key.** Service account → Keys → Add key → JSON. If the organization
     policy `iam.disableServiceAccountKeyCreation` blocks it (the default for new
     organizations), an org admin has to make an exception for this project. **Don't open the file or
     paste it anywhere.** Put it straight into Secrets Manager (5.4), then delete the local copy.
   - **Better, no long-lived key:** Workload Identity Federation from AWS. A Google workload
     identity pool trusts the service's AWS role (Pod Identity), and the pod exchanges its
     AWS credentials for a short-lived token that impersonates `devmoto-ads-mvp`. It's more
     setup, and it's the target for M2 (an Infrastructure-agent change).
4. Note the Google Ads **customer ID** (10 digits, no hyphens) and the **Merchant Center
   ID**, and check that Merchant Center is linked to the Ads account (Google Ads → Tools →
   Data manager / Linked accounts). Shopping campaigns via the API require that link and
   approved products.

### 5.4 Into Secrets Manager (via the Infrastructure agent)
- The Infrastructure agent (eks-prod) adds secret `commerce-intel/google-ads/devmoto` with
  its **eks-lifecycle retain entry in the same change**, and the Pod Identity role
  `GetSecretValue` on that one ARN. The owner applies through eks-lifecycle.
- The owner fills it in from a terminal, without echoing the value:
  `aws secretsmanager put-secret-value --secret-id commerce-intel/google-ads/devmoto --secret-string file://<key>.json`
  then deletes the key file. The customer ID and Merchant Center ID are configuration, not secrets.
- Record each step as done in [IMPLEMENTATION_STATUS.md](IMPLEMENTATION_STATUS.md) (dates only).
