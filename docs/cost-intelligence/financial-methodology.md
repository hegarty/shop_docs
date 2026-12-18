# Cost intelligence — financial methodology

Part of the [cost intelligence proposal](README.md). Status: accepted 2026-12-17 (ADR-0020). Every method has a
`method_version` stored with its results. A change of method is a new version, and old
results keep the version they were computed with.

## 1. Arithmetic rules
- **Exact rationals:** `math/big.Rat` in Go; `NUMERIC` in Postgres. No floating point
  anywhere in the money path. A linter rule forbids `float32`/`float64` in the
  `costs`, `landed`, `economics`, `agreements` and `expenses` packages.
- **Rounding:**
  - only at presentation: unit costs to 4 dp, money to 2 dp, margins to 1 dp, half away
    from zero (as the existing economics);
  - stored values are exact or `NUMERIC(20,6)`;
  - allocation remainders are assigned deterministically (§3).
- **No figure is shown when an input is missing, in another currency without a rate, or
  the denominator is zero.** The reason is shown instead.

## 2. Purchase unit cost (normalised)

```
inventory_qty      = purchase_qty × conv_numerator / conv_denominator
purchase_unit_cost = (line_total − line_discount) × fx_rate / inventory_qty
```

- **The line total is authoritative.** Suppliers often print a rounded unit price. In a
  synthetic example, 40 units at a printed "8.7" with a line total of 347.60 gives an
  exact unit cost of 8.69, not 8.70. The difference against the printed price is shown
  as an informational check (invoice-extraction.md §4).
- **Units are never assumed equal.** A wheel "set" sold as one listing is 1/1. A pack of
  10 bolts sold individually is 10/1. A "one side" part for a listing sold as a pair is
  1/2.
- **FX:**
  - `fx_rate` converts document currency to the shop currency;
  - the rate, its date and source are stored;
  - non-USD approval is blocked without them (B9).
- **Credit notes** create `kind = 'credit'` records that reduce the referenced line's
  cost. They never edit it.

## 3. Landed unit cost
```
landed_unit_cost = purchase_unit_cost + Σ (allocated expense for the line ÷ inventory_qty)
```

**Allocation methods**, chosen per expense:
- `line_value` (default, B7);
- `quantity` (inventory units);
- `weight` / `volume` (requires values on every line, else blocked);
- `manual` (amounts entered per line; they must sum exactly).

**Remainders:**
- compute exact shares;
- round each to 6 dp;
- add the remainder to the largest-basis line, ties broken by line number.

Σ allocations equals the expense amount exactly, and a test checks this.

**Invoice-level adjustments** (discounts, rounding to a round total) are expenses with a
negative amount, allocated the same way (B8).

**DDP / included freight:** when the supplier's terms include freight and duty and no
separate charge is printed, the landed cost **equals** the purchase cost, with status
`final` and the reason "included by supplier (DDP)". This is different from
"freight unknown", which leaves the landed cost `provisional` with `missing_components`
listed.

**Late expenses:**
- a freight or customs invoice arriving later creates a new `landed_cost_revisions` row
  for each affected cost record;
- earlier revisions remain, and the effective date of the purchase doesn't change.

**Double counting is prevented:**
- each expense comes from exactly one source line;
- an expense whose `applies_to_invoice_ids` includes a DDP invoice is flagged;
- the same shipment reference on two freight expenses is flagged.

## 4. Catalog "Unit Cost" (recommended, B3)

Precedence, first available wins, always labelled with source, date and basis:

1. Latest **approved** cost record with a **final** landed revision → *landed, approved*.
2. Latest **approved** cost record with a **provisional** landed revision → *landed,
   provisional (missing: …)*.
3. Latest **approved** purchase cost with no landed revision → *purchase cost
   (excludes freight and duty)*.
4. Latest **provisional** cost (proforma not final) → *provisional, from proforma*.
5. Shopify `unitCost` → *Shopify-entered, unverified* (B4).
6. Nothing → *Missing — no trusted cost source*.

"Latest" means the greatest `effective_date`, then `approved_at`. A late-arriving older
invoice doesn't displace a newer purchase.

**Other methods** are stored or derivable and offered on the history view:
- supplier-specific latest;
- **weighted average purchase cost** over a period (Σ line value ÷ Σ inventory units);
- **as-of date** (the same precedence restricted to records with
  `effective_date ≤ d` and `recorded_at ≤ d` for an as-known-then view).

A moving-average or lot-based cost (FIFO) needs received quantities and stock movements
per lot, which the platform doesn't have. It is designed for (cost records carry
quantities) but not offered.

These are **estimates for pricing decisions, not accounting cost of goods sold.** The UI
never calls them "actual" or "realised".

## 5. Estimated unit gross profit and margin
```
estimated_unit_gross_profit = selling_price − unit_cost   (same currency, same as-of date)
estimated_gross_margin      = estimated_unit_gross_profit ÷ selling_price
```

- The selling price is the variant's list price as of the date. Price history is recorded
  from go-live (B15). Sales tax is never included: Shopify list prices here exclude tax.
- Each figure states its basis: *landed* or *purchase*. A purchase-basis margin is
  labelled "before freight and duty".
- Advertising and fulfilment are **not** in gross margin. They belong to contribution
  (§7).

## 6. Kits
```
kit_cost(d) = Σ over BOM version effective at d: component quantity × component unit_cost(d)
              + packaging lines (if modelled as components)
```

- The kit is **incomplete** if any component's cost is missing, provisional, or in
  another currency. Incomplete kits show "kit cost incomplete: N of M components
  costed", and no margin.
- **Not double counted:**
  - a kit inventory item never has its own purchase cost record while a BOM applies
    (approval refuses one);
  - a kit's component purchases are costed on the components.
- **Mixed-ownership kits** (DevMoto + MXW components): each component carries its own
  classification. The kit shows DevMoto's cost for owned components, and the agreement
  outcome for partner components. Until MXW terms exist, the whole kit is "pending
  terms".

## 7. Contribution profit (M6, estimated and actual)

```
net_product_revenue       = gross product revenue − discounts − refunds   (excl. sales tax, shipping charged)
contribution_profit       = net_product_revenue − COGS estimate − directly attributed variable expenses
                            − allocated variable expenses
contribution_margin       = contribution_profit ÷ net_product_revenue
```

- **Estimated** uses list price × units and attributed expenses per unit.
- **Actual** uses order lines (requires ingestor changes) and lives in `shop_analytics`.
- **Expense classes**, reported separately:
  - *direct* (attributed to the item);
  - *allocated* (by revenue or units, with the method shown);
  - *unallocated* (kept as its own line, never forced onto items).
- **Ad metrics:** spend per product, per unit sold, attributed revenue, ROAS =
  attributed revenue ÷ spend, break-even ROAS = 1 ÷ estimated gross margin. Attributed
  metrics are labelled separately from blended (company-wide spend ÷ revenue).
- Contribution is never presented as net profit.

## 8. Corrections versus successive purchases

| Situation | What happens |
|---|---|
| A new invoice at a different price | New cost record; history shows both; "change vs previous purchase" computed |
| Wrong value approved | Correction: new record `kind='correction'`, `supersedes_id` = old; reason required; audit |
| Revised invoice (same number, new revision) | New `invoices` row with `supersedes_invoice_id`; its cost records supersede the earlier ones line by line |
| Credit note | `kind='credit'` record referencing the line it adjusts |
| Late freight | New landed revision; the purchase record is untouched |
