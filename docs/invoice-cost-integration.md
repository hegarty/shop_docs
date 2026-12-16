# Invoice-derived costs — proposed integration point (not built)

> **Superseded (2026-12-16)** by the full proposal in [cost-intelligence/](cost-intelligence/README.md)
> and [ADR-0020](adr/0020-cost-intelligence-in-product-portfolio.md). Kept for history; its ownership
> decision (Product Portfolio) carries forward.

Status: **proposal**, recorded with [ADR-0017](adr/0017-product-portfolio-service.md).
Invoice upload, AI extraction, cost approval and manual inventory adjustments are outside
the first Product Portfolio release.

## Today
- Unit cost shown by Product Portfolio is Shopify's `inventoryItem.unitCost`, read-only,
  with provenance ("Shopify inventory item unit cost, observed <time>"). 167 of 584
  variants had a cost on 2026-12-06; the rest show "missing — no trusted cost source".
- Margins are computed only when cost and price are present and in the same currency.

## Proposed shape
```
invoice (PDF) ─► extraction (proposed lines: supplier, SKU text, qty, unit cost, currency)
     │                 untrusted until approved
     ▼
review/approval (operator, audited) ─► cost_observations
     (inventory_item_id, supplier_id, unit_cost, currency, effective_date,
      source='invoice:<id>', approved_by, approved_at)
```
- **Owner:** Product Portfolio (it owns suppliers and supplier ↔ inventory item links,
  which approval needs to resolve invoice lines to stable inventory item IDs).
- **Entry point:** a third operator write workflow, "approve extracted invoice costs".
  Adding it changes the service's allowed mutation surface: it needs a new Product
  Portfolio ADR and an update to its acceptance matrix and route-surface test.
- **Read side:** the economics view picks a cost by an explicit precedence (approved
  invoice cost newer than Shopify's, else Shopify's) and always shows which one and when.
  Extracted-but-unapproved figures are never used.
- **Never written back to Shopify** without a separate decision (Product Portfolio is
  read-only toward Shopify).
- **Realized P&L** (actual sales × landed cost over a period) belongs to
  `shop_analytics` once orders and approved costs both exist.
