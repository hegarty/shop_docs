# Phase 1 campaign proposal: foot pegs (for the owner's approval)

**Status:** proposal, 2026-12-30. **Nothing is enabled and no money is committed until the
owner approves the items marked ☐ in §8.** Launch is through the Google Ads console
([RUNBOOK.md](RUNBOOK.md) §2), because the platform has no Google Ads API access yet
([README.md](README.md), blockers).

**What this is based on.** The plan was written without access to the Google Ads account,
Merchant Center, the live store or Product Portfolio data: there are no Google credentials
on the platform, and the documentation session had no AWS credentials. Each figure below
is either a **fact** (cited), an **owner input** (left blank, filled in the console or the
operator app, not in this public repository) or an **assumption** (labelled). No keyword
volumes, CPCs, conversion rates or expected costs are invented.

## 1. Campaign type: Standard Shopping first

| Option | Fit for DevMoto today | Verdict |
|---|---|---|
| **Standard Shopping** | Uses the Merchant Center feed already fed by Shopify. You control exactly which products run (product groups), see search terms, can add negatives, and get product-level reporting. Works with manual CPC or Maximize clicks before any conversion history exists. | **Recommended for the pilot** |
| Performance Max | Runs across Search, Shopping, YouTube, Display, Discover, Gmail and Maps. Its bidding is driven by conversions, so it needs conversion data the account may not have yet. Less placement and search-term control. Audience signals and search themes are **signals, not targeting limits**: Google can show ads beyond them. | Later (M7 experiment), once purchase tracking is verified and there are conversions to learn from |
| Search (text ads) | Good for exact high-intent queries ("surron foot pegs"). Needs keyword research. Keyword Planner volumes in the console are free to view. Text ads show no product image or price. | Optional second campaign (§6), only if the owner wants it today |

**Why Shopping, not PMax, for a pilot of about 10–20 SKUs:** the aim of Phase 1 is to start
collecting clean, product-level data. Standard Shopping gives search terms, product-level
cost, and a strict list of which products are in the campaign. PMax would spread a small
budget across channels before the account has a conversion signal.

## 2. Naming convention

`DM | <type> | <category> | <geo> | <yyyy-mm>` → **`DM | Shopping | PEG | US | 2026-12`**

Ad groups: `PEG | <model family>` (e.g. `PEG | Sur-Ron`). The category code is the SKU
guideline's (`PEG`, [sku-guideline](../../sku-guideline/README.md)), so ads, products
and SKUs share one vocabulary, and the ingestor's `utm_campaign` can be joined to it (§5).

## 3. Product selection

**Category:** foot pegs (`PEG-*`: pegs, peg brackets, peg hardware). The model codes in the
catalog include `LBX`, `UB`, `ER`, `YZ`, `TUT` (SKU guideline v1.3 examples).

**Include a SKU only if all of these are true** (checked in the operator app and Merchant
Center, [RUNBOOK.md](RUNBOOK.md) §1.4):

1. **Approved** in Merchant Center (Products → Needs attention is empty for it), not "Limited" or "Disapproved".
2. **In stock** at launch, and not likely to run out within the 4-week pilot at the current sales pace (Product Portfolio item page: stock and units sold).
3. **Owned stock or Collective, recorded:** Collective items stay out of the first campaign unless their margin after the Collective split is known. Their economics differ (README §"Business context").
4. **Unit cost is known** (an approved cost record in Product Portfolio) and **gross margin ≥ the owner's floor** (owner input, ☐ §8).
5. **Price ≥ the owner's minimum** (owner input). At low prices, a single click cost is a large share of the margin.
6. **The feed title names the bike** (e.g. "Sur-Ron Light Bee X"). Shopping matches searches to titles, so a title without the model name won't show for model searches. Fix titles in Shopify, not in Merchant Center.

**Result:** a list of SKUs in the console's product group (subdivide by *Item ID* or a
custom label). Keep the list out of this repository.

**Break-even ROAS per SKU.** The platform's code calculates it later (M4). For the pilot, use this formula:

```
variable cost per order  = landed unit cost + fulfilment + shipping paid by DevMoto
                           + payment fees (≈ % of price) + returns allowance
contribution before ads  = net price − variable cost per order
break-even ROAS          = net price ÷ contribution before ads
break-even CPA           = contribution before ads
```

A SKU whose break-even ROAS is above about 5 (contribution under 20 % of price) is a poor
pilot candidate. That threshold is an **assumption**, not a fact; the owner sets it.

## 4. Bidding, budget and geography

| Setting | Proposal | Why |
|---|---|---|
| Bidding | **Manual CPC**, default bid ☐ (owner), Enhanced CPC off if the console still offers it. Alternative: **Maximize clicks** with a max CPC limit ☐ | No conversion history yet. Smart bidding (Target ROAS / Maximize conversion value) needs conversions to learn. Revisit after ≈ 30 conversions (Google's guidance for tROAS is history-dependent; check the console's recommendation at the time). |
| Daily budget | ☐ owner, as an average daily budget | **Google can spend up to 2× the average daily budget on one day, and up to 30.4× in a calendar month** ([Google Ads Help: about average daily budgets](https://support.google.com/google-ads/answer/2375423)). Choose the daily figure from the monthly loss you would accept on a test, divided by 30.4. Example arithmetic, not a recommendation: $20/day → at most $608/month. |
| Campaign priority | Low (only matters if another Shopping campaign exists) | |
| Networks | Search Network on, **Search partners off**, Display off | Keeps the first data clean |
| Locations | United States (or the countries the store actually ships to ☐), **"Presence: people in or regularly in"** your locations, not "interest in" | Avoid paying for clicks from places you don't ship to |
| Schedule | All day | Not enough data to restrict |
| Inventory filter | Only the product group from §3; everything else **Excluded** | Strict targeting, unlike PMax signals |
| Conversion goal | Account default **Purchase** only, from the Google & YouTube app action | Other actions (add to cart, page view) are secondary |

## 5. Tracking that joins to platform data

- **Auto-tagging on** (Account settings), so `gclid` reaches Google's conversion tracking.
- **Final URL suffix** at the campaign level:
  `utm_source=google&utm_medium=cpc&utm_campaign={campaignid}&utm_content={adgroupid}&utm_term={keyword}`
  The ingestor already stores each order's last-visit UTM fields and classifies `cpc`
  from `google` as `paid_search` (shop_ingestor `internal/normalize/detail.go`). With
  this suffix, orders can be joined to the Google campaign ID without the API, starting today.
  Shopping has no keywords, so `{keyword}` is empty there; that's expected.

## 6. Optional: Search campaign `DM | Search | PEG | US | 2026-12` (approve separately)

Only if the owner wants exact-intent text ads alongside Shopping. **Keywords are
hypotheses**. Check every one in Keyword Planner (Tools → Keyword Planner → *Get search
volume and forecasts*) before launch, and drop any that show no volume.

- **Ad groups / keyword themes (phrase or exact match):** "<model> foot pegs" and "<model>
  pegs" for each model family carried (Sur-Ron Light Bee X, Sur-Ron Ultra Bee, E Ride Pro,
  Talaria, Yozma/Tuttio, whichever the selected SKUs fit), "electric dirt bike foot pegs",
  "surron foot pegs", "ultra bee foot pegs".
- **Negative keywords (both campaigns, as a shared list `DM negatives`):** `bmx`,
  `bike pegs` (BMX axle pegs), `scooter`, `stl`, `3d print`, `free`, `used`, `diy`,
  `how to`, `install video`, `harley`, `passenger pegs motorcycle` (only if no passenger
  pegs are sold). These are hypotheses: review the search-terms report on days 3, 7 and 14
  and add more.
- **Responsive search ad:** up to 15 headlines (30 chars) and 4 descriptions (90 chars).
  Drafts follow; **check each claim against the product page before use** (material,
  fitment, shipping). Remove any you can't back up.
  - Headlines: `Sur-Ron Foot Pegs` · `Ultra Bee Foot Pegs` · `Light Bee X Foot Pegs` ·
    `Wide Platform Foot Pegs` · `Bolt-On Fit, No Mods` · `Ships From the US` ·
    `DevMoto E-Moto Parts` · `Grip in Mud and Wet` · `Upgrade Your E-Moto Pegs`
  - Descriptions: `Aftermarket foot pegs made for Sur-Ron, Talaria and E Ride. Check fitment and order today.` ·
    `Wider, grippier pegs for electric dirt bikes. Bolt-on install with your stock mounts.`
- **Landing pages:** the foot peg collection page, filtered by model where the theme
  allows it. Never the home page. Each must show fitment, price and stock above the fold.

## 7. Success metrics for the 4-week pilot

| Metric | Source | Read after |
|---|---|---|
| Products approved / limited / disapproved | Merchant Center | Day 1 |
| Impressions, clicks, CTR, avg CPC | Google Ads | Day 3 (learning noise before that) |
| Search terms: share irrelevant | Google Ads search-terms report | Days 3, 7, 14 |
| Purchases (Google) vs `paid_search` orders with `utm_source=google` (platform) | Google Ads + ingestor | Weekly. The gap shows whether tracking is duplicated or missing |
| Cost per purchase vs break-even CPA per SKU | Google Ads + §3 | Week 2 onward. **Expect too few conversions to conclude anything in week 1** |
| Contribution after ads | §3 formula until M4 automates it | End of pilot |

**Stop or pause conditions** (owner can pause any time): spend ≥ 2× break-even CPA with no
purchase; a stockout of a top SKU; Merchant Center disapproval of most of the group; a
tracking duplication found.

## 8. Approval checklist (owner)

- ☐ Campaign type: Standard Shopping (§1)
- ☐ SKU list from §3 rules (kept in the console, not in this repository)
- ☐ Margin floor and minimum price for selection (§3)
- ☐ **Average daily budget: $____** (max monthly ≈ 30.4 ×)
- ☐ Bidding: Manual CPC at $____ default, or Maximize clicks with a max CPC of $____
- ☐ Locations: United States (or: ____)
- ☐ Optional Search campaign (§6), with its own budget: $____/day, or not now
- ☐ Enable after the RUNBOOK §1 checks pass (tracking verified, no duplicates)
