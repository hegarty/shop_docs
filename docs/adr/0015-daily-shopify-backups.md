# ADR-0015: Daily product and inventory backups, outside EKS

## Status
Accepted 2026-11-30; **revised 2026-12-01** — narrowed to products and inventory only, S3
only. Orders and customers are ingested in real time instead, and live catalog/inventory
state in RDS belongs to that ingestion side
([ADR-0016](0016-real-time-catalog-inventory-and-customer-ingestion.md)), not to the
backup. **Updated 2026-12-02** with what implementation settled: client credentials
authentication and a fourth scope, verification against the store's own exports, and the
AWS resources (see "Implementation notes"). Implementation:
[`hegarty/shop_backup`](https://github.com/hegarty/shop_backup).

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
EventBridge Scheduler (daily, 03:00 store time) ──► Lambda (Go, arm64, outside any VPC)
    reads the Shopify app's client ID/secret from Secrets Manager
    exchanges them for a 24-hour Admin API token (client credentials grant)
    paginated GraphQL Admin API: metafield definitions, locations, products+variants,
    inventory levels
    writes the snapshot to S3, manifest last
```
- **A new repo, `shop_backup`**: different runtime and deploy path (a Lambda, not Flux on
  EKS) and its own permissions.
- **Outside EKS, outside the VPC**: it needs only Shopify's API and S3 — no cluster, no
  NAT — so it keeps running while `eks-prod` is torn down.
- **Paginated GraphQL, not Bulk Operations**: at this catalog size (~210 products) a run
  takes about 90 seconds within one invocation, with no start/wait/download coordination. The
  exporter sits behind an interface so a Bulk Operations implementation can replace it if
  the catalog grows into the thousands.
- **Least privilege**: the Lambda role can read one secret, write (not read, list or
  delete) objects under its tenant's prefix, and write its own logs. The Shopify app has
  four read-only scopes: `read_products`, `read_inventory`, `read_locations` and
  `read_metaobjects` (taxonomy metafields such as color reference metaobjects; without
  the scope their values come back empty).
- **Its own Shopify app**: a Dev Dashboard app (`DevMoto-BackUps`) authenticating with the
  client credentials grant, separate from `shop_ingestor`'s app. No long-lived token is
  stored: each run exchanges the client ID/secret for a token that lasts 24 hours.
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
- Bucket: versioning, SSE-S3, public access blocked, TLS-only bucket policy, **S3 Object
  Lock** (governance mode, 365-day default retention on every object version) so a bad
  run or a leaked credential can add versions but not delete or overwrite history.
  Governance rather than compliance, so a human with `s3:BypassGovernanceRetention` can
  still clean up a mistake; nothing on the platform has that permission. Retained across
  `eks-lifecycle down`.
- Retention: **keep every daily snapshot**, moved to Glacier Instant Retrieval after 90
  days (still restorable immediately). A snapshot is about 7 MB. This is a default;
  revisit if size grows.
- Alerting: a CloudWatch alarm on any failed invocation, and one on **no completed
  snapshot in 26 hours** (counted from the function's own success log line), which
  catches every cause — errors, timeouts, a disabled schedule, a deleted function. Both
  notify an SNS topic.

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
- The backup has its own Shopify app and secret, `commerce-intel/shopify/devmoto-backup`
  (`{"client_id", "client_secret"}`), separate from `commerce-intel/shopify/devmoto`.
- Changing the app's scopes needs a store action: releasing a version with a new scope
  doesn't grant it to an existing installation. Uninstall the app in the store admin and
  install it again from the Dev Dashboard. A run checks the granted scopes first and
  fails, before fetching anything, if one is missing.

## Implementation notes (2026-12-02)

### Verified against the store's own exports
A full run (211 products, 661 product CSV rows, 11,680 inventory rows, ~90 s) was compared
with the store's own Shopify exports:
- `products.csv`: same 66-column header in the same order; for every exported product,
  the same rows and all 3,432 cells identical.
- `inventory.csv`: same 20 locations in the same order, every exported row found; 8 of
  18,000 cells differed, all one unit of stock on four SKUs that sold between the export
  and the run.

The first run found three differences, all fixed: empty metaobject values (the missing
`read_metaobjects` scope), an extra column for a `rating` metafield (Shopify's export
leaves rating metafields out), and `0` instead of a blank unit price.

### AWS resources
All in the `eks-prod` account, as Terragrunt units under
`eks-prod/us-east-1/workloads/commerce-intel/`, and all **retained** by `eks-lifecycle`:

| Unit | Module | What |
|---|---|---|
| `s3/shop_backups` | `s3` v1.1.0 | The snapshot bucket (Object Lock, versioning, TLS-only) |
| `s3/lambda_artifacts` | `s3` v1.1.0 | Lambda deployment zips |
| `secrets/shopify_devmoto_backup` | `secrets-manager` v1.0.0 | The app's client credentials (adopted; populated out-of-band) |
| `shop_backup/devmoto` | `shop_backup` v1.0.0 | Function, roles, schedule, log group, alarms, SNS topic |

- **Deploying**: `make publish` in `shop_backup` uploads the zip as
  `shop_backup/<commit>/backup.zip`, refusing a dirty tree and never overwriting a key.
  The function unit pins that key (and the object version), so a deploy is a reviewed
  `eks-prod` change. A CI publish via GitHub OIDC can replace the manual step once the
  OIDC roles exist.
- **Retries**: Scheduler retries a failed invoke twice; Lambda retries a failed run once.
  A rerun is safe — the day's keys get new object versions, and the earlier ones stay
  locked.
- **No reserved concurrency**: the account's Lambda limit is 10, and AWS requires 10 to
  stay unreserved. With one run a day, overlap isn't a practical risk.
- **Alert delivery**: the SNS topic is created without subscribers; an email subscription
  is added out-of-band.
