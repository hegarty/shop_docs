# DevMoto SKU Construction Standard

The platform-owned, versioned naming policy for DevMoto SKUs.

- **Current version: 1.3** — stable path [`current.html`](current.html) (always the
  current edition; [`CURRENT`](CURRENT) names its version).
- Published editions, never edited after publication:
  - [`versions/v1.3.html`](versions/v1.3.html) — December 2026, new SKUs only; D1–D5 closed
  - [`versions/v1.2.html`](versions/v1.2.html) — December 2026, evidence review
  - [`versions/v1.1.html`](versions/v1.1.html) — October 2026, the supplied baseline

Rendered pages (GitHub Pages, served from `main` `/docs`; enabled 2026-12-15 by the owner's
decision so the guideline can be shared by link, e.g. with the 3PL):

- Current edition: <https://hegarty.github.io/shop_docs/sku-guideline/current.html>
- A specific edition: `https://hegarty.github.io/shop_docs/sku-guideline/versions/v<x>.html`

`docs/.nojekyll` makes Pages serve files as they are (no Jekyll build). Everything under
`docs/` is published, which changes nothing about exposure because the repository is public.

## Who applies it

[`shop_product_portfolio`](https://github.com/hegarty/shop_product_portfolio)'s SKU
reservation workflow (package `internal/skuguide`) implements exactly the version in
`CURRENT`, shows that version to the operator, and records it on every reservation. See
[ADR-0018](../adr/0018-versioned-sku-guideline.md).

## Changes in 1.3 (summary — full log in §17 of the edition)

**Every existing SKU is frozen** (owner decision, 2026-12-15): the 3PL uses them, so none is
edited, mapped or recategorized. The standard now governs new SKUs only, and the v1.1
mapping/migration sections are retired. Open decisions D1–D5 are closed: seven more fitment
codes plus `RTM` for the RTR bike (`RTR` stays “rotor”), model order = the §4 table order,
no pack code for a single unit (`1PK` not used), `MXW-` the only vendor namespace, and a new
`HDW` category for whole-bike fastener kits. A new §18 separates SKUs from GS1 barcodes.

## Changes in 1.2 (summary — full log in §17 of the edition)

No construction rule changed. Examples that do not match the catalog were corrected
(including `BDY-LBX-IGN-CF`, which contradicted the §12 ICF rule), legacy patterns in the
live catalog were documented (§15), and ambiguities became open decisions D1–D5 (§16)
instead of rules inferred from examples. Evidence: the full Shopify catalog on 2026-12-06
(211 products, 584 variants), read from the `shop_backup` snapshot of that day. Only
aggregate counts and SKU codes appear here; no store export is committed.

## Publishing a new version

1. Copy the current edition to `versions/v<next>.html`, change it, and add a §17-style
   change log with rationale. Close open decisions only with a named owner and date.
2. Copy it to `current.html` (adjust the `versions/` link prefix) and update `CURRENT`.
3. In the same release of `shop_product_portfolio`: update `internal/skuguide`
   (tables, gates, `Version`), its Go fixtures, and the acceptance checks that assert the
   version.
4. `scripts/check-sku-guideline.sh` (run in CI) checks that `current.html` matches the
   edition `CURRENT` names and that every earlier edition still exists.
