# ADR-0016: Real-time catalog, inventory and customer ingestion

## Status
Accepted (2026-12-01). Extends `shop_ingestor` beyond orders. Builds on ADR-0012 (webhook
as change notification) and ADR-0014 (EventBridge → SQS delivery). Separated from backups
on purpose — see [ADR-0015](0015-daily-shopify-backups.md).

## Context
Until now the platform ingested only orders. The owner wants inventory tracked in real
time and customers ingested as they're created and changed, while backups stay a separate
daily snapshot (ADR-0015). The original brief already names the canonical events these
produce (`inventory.changed`, `customer.created`) and the analytics they enable
(`inventory.low_stock`, `customer.repeat_rate`).

## Decision

### Same pipeline as orders
```
Shopify webhook ──► EventBridge ──► SQS (ADR-0014) ──► shop_ingestor
    → raw archive (S3) → re-fetch current state via GraphQL (ADR-0012)
    → upsert RDS → publish canonical event on Redpanda
```
- **Topics** (subscriptions created by the user, as for orders):
  - Catalog: `products/create`, `products/update`, `products/delete`
  - Inventory: `inventory_levels/update`, `inventory_levels/connect`,
    `inventory_levels/disconnect`
  - Customers: `customers/create`, `customers/update`, `customers/delete`
- **A webhook means "this changed"**: the ingestor re-fetches the product, inventory level
  or customer through GraphQL and stores the current state, so late, duplicated or
  out-of-order deliveries still come out right. The one exception is a delete: there is
  nothing to re-fetch, so it's recorded from the event.
- **Reconciliation covers drift.** The existing reconciliation job gains a periodic full
  pass over products, inventory levels and customers, so a missed webhook is corrected
  within one cycle, exactly as for orders.

### What RDS holds (schema owned by `shop_ingestor`)
- **Catalog and inventory: current state.** `products`, `product_variants`, `locations`,
  `inventory_levels` (per variant × location: available, on hand, updated at). Deleted
  products are marked deleted, not removed.
- **Customers: kept indefinitely**, upserted by Shopify ID, never deleted except by an
  erasure request (below).

### Canonical events (Redpanda)
`inventory.changed` (variant, location, old/new available, source), `catalog.product.updated`
/ `catalog.product.deleted`, `customer.created` / `customer.updated`. They carry IDs and
quantities — never customer personal data in event payloads. Consumers that need customer
detail read RDS.

### Customer data protection
- **Customer personal data enters the platform here** (names, emails, addresses): in the
  raw archive, in RDS, and in RDS snapshots. It is never logged, never in event payloads,
  and only the ingestor's role can read it.
- **Erasure:** when a customer asks Shopify to erase their data, the platform deletes
  their personal fields from RDS and records that the erasure happened. Older copies —
  raw-archive objects and RDS snapshot exports — must be purged or allowed to expire;
  their retention is set with that in mind.
- **Long-term copies:** RDS automated backups stop at 35 days, so RDS snapshots are
  exported to S3 for the indefinitely-kept customer table. Export requires a
  customer-managed KMS key (~$1/month) — the platform's first CMK, accepted for this.

## Alternatives considered
- **Deriving live inventory from the daily backup**: rejected — at best a day stale, and
  it couples tracking to the backup (ADR-0015).
- **Storing webhook payloads directly, without re-fetching**: rejected for the same
  reasons as ADR-0012 — one tested normalization path, safe with out-of-order delivery.
- **A separate service for catalog/inventory**: rejected — same source, same delivery
  path, same idempotency and archive; a second ingestor would duplicate all of it.

## Consequences
- Inventory is current while the cluster is up. While it's down, changes wait in SQS
  (up to 14 days) and are applied in order of arrival on the next `up`; reconciliation
  fixes anything older.
- **Inventory webhooks are the highest-volume topic** (one per stock change, including
  every order line). SQS and the ingestor batch-consume; the re-fetch costs one GraphQL
  call per event, well inside Shopify's rate limits at this store's volume.
- Shopify must allow the custom app access to customer data, and its token needs
  `read_products`, `read_inventory`, `read_locations` and `read_customers`. Check the
  current requirements for protected customer data before subscribing.
  Since 2026-12-28 the ingestor has its own Shopify app and gets short-lived tokens by
  client credentials ([ADR-0021](0021-ingestor-order-lines-attribution-and-own-app.md));
  these scopes are added to that app, and any `write_` scope is refused at start-up.
- New alerts: inventory drift found by reconciliation above a threshold; SQS age (already
  in ADR-0014).
