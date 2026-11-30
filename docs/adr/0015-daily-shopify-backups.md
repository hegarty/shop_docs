# ADR-0015: Daily Shopify backups in a dedicated service, outside EKS

## Status
Accepted (2026-11-30). Implementation: [`hegarty/shop_backup`](https://github.com/hegarty/shop_backup).

## Context
The store's own data (products, inventory, customers, orders) lives only in Shopify. The
platform so far keeps a derived subset: normalized orders and the raw webhook archive.
Nothing could restore the catalog if products were deleted or damaged. The owner wants a
daily backup **in a format Shopify can re-import**, before the ingestion path goes live.

Shopify imports products from a CSV (one row per variant, extra rows for images, and one
column per product metafield definition, so the column set varies by store) and inventory
from a **separate** per-location CSV; the product CSV carries no quantities. Re-importing
customers or orders is not expected to be needed.

## Decision

### A new repository, `shop_backup`
It deploys differently from the other services (a scheduled Lambda, not Flux on EKS), has
its own permissions (write to the backup bucket; no access to the event bus), and does a
different job (disaster recovery for the store, not analytics). It is governed like every
other repo (ADR-0011). The 5-repo layout of Milestone 0 was a starting point, not a limit.

### What is captured, and where
Every day, a snapshot under `s3://<backup-bucket>/<tenant>/<YYYY-MM-DD>/`:

| File | Purpose |
|---|---|
| `products.jsonl` | Full-fidelity export (Bulk Operations API) — the **source of truth** |
| `products.csv` | Shopify product import format — re-importable |
| `inventory.csv` | Shopify inventory import format, per location — re-importable |
| `customers.jsonl`, `orders.jsonl` | Full exports |
| `manifest.json` | Written last: counts, SHA-256s, API version, exact CSV header. No manifest = incomplete snapshot |

- JSONL is kept next to the CSV because the CSV can't carry everything (collections,
  variant metafields, non-image media, translations); a better CSV can always be
  regenerated from an old snapshot.
- The CSV header is built from the store's metafield definitions at backup time and
  recorded in the manifest.
- **Product images are not copied.** The CSV references Shopify CDN URLs; restoring a
  deleted product relies on them still resolving. Accepted by the owner.

RDS holds:
- **Products, variants and inventory: latest only**, replaced on each load.
- **Customers: kept indefinitely**, upserted by Shopify ID and never deleted.
- **Orders:** the existing `orders` table (`shop_ingestor`), which already only grows.

RDS is loaded from S3 by the platform when the cluster is up: S3 is the record, RDS a
projection of it.

### Where it runs: outside EKS
EventBridge Scheduler starts a Lambda daily, which starts Shopify bulk operations.
Shopify's `bulk_operations/finish` webhook arrives over the EventBridge path from
ADR-0014 and triggers the Lambda that downloads the JSONL, writes the CSVs and the
manifest. It needs only Shopify's API and S3 — no VPC, no NAT — so backups keep running
while `eks-prod` is torn down.

### Protecting the backups
- Backup bucket: versioning, SSE, public access blocked, and **S3 Object Lock** (governance
  mode) so a bad run or a leaked credential can't delete history. Retained across
  `eks-lifecycle down`, like the raw archive.
- Snapshot retention: **keep every daily snapshot** (a snapshot is kilobytes to a few MB),
  moved to a cheaper storage class after 90 days. This is a default; revisit if size grows.
- RDS: **snapshots exported to S3**. RDS automated backups stop at 35 days, so long-term
  copies of the indefinitely-kept customer table come from snapshot exports.

## Alternatives considered
- **A command inside `shop_ingestor`**: rejected — different runtime, deploy path and
  permissions; it would widen the ingestor's IAM role to the backup bucket.
- **A Kubernetes CronJob on EKS**: rejected — no backups while the cluster is down, which
  is exactly when the platform is most likely to be in an unusual state.
- **Shopify's own CSV export (emailed/manual)**: not automatable and no full-fidelity copy.
- **Copying product images to S3**: declined by the owner.

## Consequences
- **Customer personal data enters the platform for the first time** (names, emails,
  addresses), in S3 snapshots and indefinitely in RDS. Until now the platform deliberately
  stored none. That raises the bar: customer data is never logged, the bucket and RDS stay
  private and encrypted, and access is limited to the roles that need it.
  - When a customer asks Shopify to erase their data, the platform must act on it: delete
    them from RDS and record that they were erased. Copies inside older S3 snapshots and
    RDS snapshot exports remain until those copies are removed. Object Lock retention has
    to be set with that in mind.
- **RDS snapshot export requires a customer-managed KMS key** (~$1/month) — the first CMK
  on a platform that has avoided them for cost (cost-model). Accepted for this purpose.
- Restores are manual and documented: import `products.csv`, then `inventory.csv`, from a
  chosen day's snapshot.
- New alerts: no complete snapshot (no manifest) for a day; bulk operation failed.
