# Cost intelligence — commercial agreements and MXW

Part of the [cost intelligence proposal](README.md). Status: accepted 2026-12-17 (ADR-0020). **No MXW terms are
assumed.** The models below are candidates, not confirmed arrangements.

## 1. Design
- **Separate from purchase costs.** An agreement says *who owns the goods, who earns
  what, who pays which expense and how settlement works*. Purchase cost records say
  what DevMoto paid a supplier. An item under a consignment-style agreement may have no
  DevMoto purchase cost at all.
- **Versioned and effective-dated.**
  - `agreement_versions` rows are approved by `agreement_approver`.
  - A new version applies from its `effective_from`. Earlier periods keep the version
    in force then.
  - A retroactive change is a new version with `retroactive_amendment_of` set and its
    own approval. Reports show both "as originally calculated" and "as amended".
- **Scope rules.**
  - A version applies to items by rule: `sku_prefix` (seeded with `MXW-`) or explicit
    `inventory_item` lists.
  - The resolved, dated classification per item is stored in
    `item_commercial_classification` with *how* it was resolved. The prefix is a
    starting rule, not the permanent mechanism.
  - When an item's SKU changes, its classification is re-resolved from that date, and
    earlier periods are unaffected.
- **A pending model is first-class.** `model = 'pending'`, `inventory_owner = 'unknown'`.
  Every profitability figure for those items shows **"Commercial terms pending —
  profitability unavailable"**, and portfolio totals exclude them with a count shown.

## 2. Candidate models and the terms each needs

| Model | Key `terms` fields | DevMoto revenue (subject to principal-vs-agent assessment) |
|---|---|---|
| Consignment | owner = partner; remittance basis (% of net sales or fixed per unit); title-transfer event | Commission/margin retained, or gross if DevMoto is principal |
| Fulfilment-only | per-order / per-unit / storage fees | Fulfilment fees only |
| Revenue share | DevMoto % of net product revenue; definition of net | DevMoto share |
| Fixed remittance | amount per unit sold payable to partner | Sale price − remittance |
| Per-unit fulfilment fee | fee per unit shipped | Fee |
| Percentage commission | % of transaction value; inclusions | Commission |
| Wholesale / reseller | DevMoto buys at a wholesale price → normal purchase cost records | Full sale, COGS = wholesale |
| Hybrid | ordered list of the above components | As composed |

**Every model must also fill in:**
- `expense_responsibility`, for each of inbound freight, outbound shipping, fulfilment
  and storage, payment fees, advertising, returns and chargebacks, and loss and damage
  (`devmoto` | `partner` | `split:<rule>` | `unknown`);
- `settlement`: frequency, basis (orders paid or orders fulfilled), timing, and the
  reconciliation document.

**Reporting** keeps these separate:
- customer transaction value;
- DevMoto recognised revenue;
- amount payable to the partner;
- DevMoto-incurred expenses;
- DevMoto contribution;
- settlement status.

The accounting treatment (principal vs agent) is the owner's and the accountant's
decision. The model stores the facts that decision needs; it doesn't make it.

## 3. Information needed from DevMoto about MXW

1. Who owns the physical inventory while it is in DevMoto's (or the 3PL's) possession?
2. Does ownership ever transfer to DevMoto, and when (receipt, sale, never)?
3. Who sets the selling price, and can DevMoto discount it?
4. What does DevMoto keep from each sale: a percentage, fixed amount, fee per unit or
   order, or a margin over a wholesale price?
5. How and when is MXW paid (per order, monthly, on payout)? Against what statement?
6. Who pays inbound freight and duties for MXW goods?
7. Who pays outbound shipping, and does shipping charged to the customer belong to whom?
8. Who pays 3PL fulfilment, pick-and-pack and storage for MXW items?
9. Who bears payment processing fees?
10. Who pays for advertising that promotes MXW products, and is any of it shared?
11. Who is financially responsible for returns, refunds and chargebacks?
12. Who bears the risk of lost or damaged inventory?
13. How are discounts and promotions on MXW items funded?
14. How are kits mixing DevMoto and MXW components priced, and how is revenue split?
15. How are settlements reconciled, and what record does MXW send or expect?
16. Are MXW sales made through **Shopify Collective**? `shop_ingestor` already classifies
    Collective orders by tag and partner. If so, Collective's own payout and fee
    mechanics answer several of the above.
17. Is there a written agreement? It would be stored as a supporting document for
    version 1.
18. Should items outside the `MXW-` namespace ever fall under the agreement, or MXW items
    fall outside it?

## 4. Implementation notes
- **Seeded state:**
  - partner "MXW" with agreement version 1, `model = 'pending'`;
  - scope `sku_prefix: MXW-`;
  - an approval is still required to activate even the pending version, so its
    creation is audited.
- **Order-level figures** (recognised revenue, payable to partner, settlement status)
  need order lines with variant IDs. Until then, MXW reporting is catalog-level only
  (classification counts, stock on hand, pending status).
