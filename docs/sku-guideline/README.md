# DevMoto SKU Construction Standard

The platform-owned, versioned naming policy for DevMoto SKUs.

- **Current version: 1.2** — stable path [`current.html`](current.html) (always the
  current edition; [`CURRENT`](CURRENT) names its version).
- Published editions, never edited after publication:
  - [`versions/v1.2.html`](versions/v1.2.html) — December 2026, evidence review
  - [`versions/v1.1.html`](versions/v1.1.html) — October 2026, the supplied baseline

GitHub shows `.html` files as source. To read one rendered, open it from a clone, or
enable GitHub Pages for this repository (not enabled; an owner decision).

## Who applies it

[`shop_product_portfolio`](https://github.com/hegarty/shop_product_portfolio)'s SKU
reservation workflow (package `internal/skuguide`) implements exactly the version in
`CURRENT`, shows that version to the operator, and records it on every reservation. See
[ADR-0018](../adr/0018-versioned-sku-guideline.md).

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
