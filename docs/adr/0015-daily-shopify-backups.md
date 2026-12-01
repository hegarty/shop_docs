# ADR-0015: Daily product and inventory backups, outside EKS

## Status
Accepted 2026-11-30; **revised 2026-12-01** — narrowed to products and inventory only, S3
only. Orders and customers are ingested in real time instead, and live catalog/inventory
state in RDS belongs to that ingestion side
([ADR-0016](0016-real-time-catalog-inventory-and-customer-ingestion.md)), not to the
backup. Implementation: [`hegarty/shop_backup`](https://github.com/hegarty/shop_backup).

## Context
The store's catalog (products, variants, metafields) and its stock levels live only in
Shopify. If products are deleted, damaged or badly edited, nothing on the platform could
put them back. The owner wants a daily backup **in a format Shopify can re-import**.

Two jobs that look similar are deliberately kept apart:

| | Backup (this ADR) | Real-time tracking (ADR-0016) |
|---|---|---|
| Answers | "What did the catalog look like on day X, and can I put it back?" | "What is stock right now, and how did it change?" |
| Trigger | Daily schedule (pull) | Shopify webhooks (push) |
| Output | Unchangeable dated snapshots in S3 | Current state in RDS + events on Redpanda |
| Correct means | Complete and re-importable | Up to date and accurate over time |

Shopify has no scheduled backup it can push: webhooks carry individual changes, not a full
copy. A snapshot exists only if we pull one from the Admin API.

Shopify imports products from a CSV (one row per variant, extra rows for additional
images, one column per product metafield definition, so the column set varies by store)
and quantities from a **separate** per-location inventory CSV — the product CSV carries
none.

## Decision

### Scope
Products (with variants, options, metafields, image references) and inventory levels per
location. **Not** orders or customers (ADR-0016). **Not** product image files: the CSV
references Shopify CDN URLs, and restoring a deleted product relies on them still
resolving — accepted by the owner.

### How and where it runs
```
EventBridge Scheduler (daily, store time zone) ──► Lambda (Go, outside any VPC)
    reads Shopify token from Secrets Manager
    paginated GraphQL Admin API: metafield definitions, products+variants, inventory levels
    writes the snapshot to S3, manifest last
```
- **A new repo, `shop_backup`**: different runtime and deploy path (a Lambda, not Flux on
  EKS) and its own permissions.
- **Outside EKS, outside the VPC**: it needs only Shopify's API and S3 — no cluster, no
  NAT — so it keeps running while `eks-prod` is torn down.
- **Paginated GraphQL, not Bulk Operations**: at this catalog size (~50 products) a run
  takes seconds within one invocation, with no start/wait/download coordination. The
  exporter sits behind an interface so a Bulk Operations implementation can replace it if
  the catalog grows into the thousands.
- **Least privilege**: the Lambda role can read one secret and write to one bucket prefix;
  the Shopify token needs only `read_products`, `read_inventory`, `read_locations`.
- **It never touches RDS or Redpanda.** A platform bug or corruption can't damage a backup,
  and a backup can't overwrite live data.

### What a snapshot contains
Under `s3://<backup-bucket>/<tenant>/<YYYY-MM-DD>/` (UTC date of the run):

| File | Purpose |
|---|---|
| `products.jsonl` | Full-fidelity export — the **source of truth** (keeps what the CSV can't: collections, variant metafields, non-image media) |
| `products.csv` | Shopify product import format — re-importable |
| `inventory.csv` | Shopify inventory import format, per location — re-importable |
| `manifest.json` | Written last: counts, SHA-256s, API version, exact CSV header. No manifest = incomplete snapshot |

### Protecting the backups
- Bucket: versioning, SSE-S3, public access blocked, **S3 Object Lock** (governance mode)
  so a bad run or a leaked credential can't delete history. Retained across
  `eks-lifecycle down`.
- Retention: **keep every daily snapshot**, moved to a cheaper storage class after 90
  days. A snapshot is kilobytes to a few MB. This is a default; revisit if size grows.
- Alerting: a CloudWatch alarm on Lambda errors and on a day with no manifest.

## Alternatives considered
- **Bulk Operations API**: deferred — needed only at thousands of products.
- **Kubernetes CronJob on EKS**: rejected — no backups while the cluster is down.
- **ECS Fargate scheduled task**: works, but more infrastructure than one function needs.
- **Scheduled GitHub Actions workflow**: rejected — the Shopify token would sit in a public
  repo's Actions secrets.
- **Loading RDS from the backup** (the first version of this ADR): rejected — it couples
  the backup to the live database; live state now comes from ADR-0016.
- **Copying product images to S3**: declined by the owner.

## Consequences
- Restores are manual and documented: import `products.csv`, then `inventory.csv`, from a
  chosen day's snapshot. The runbook is tested once against a development store.
- Each snapshot is the state at run time; inventory between runs is only in ADR-0016's
  tracking.
- Backup and tracking both read products and inventory from Shopify, independently. That
  duplication is deliberate; shared query code can live in `shop_platform`, but neither
  depends on the other running.
- The Shopify custom app needs the read scopes above; the token is the existing
  `commerce-intel/shopify/devmoto` secret.
