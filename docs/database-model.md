# Database Model

PostgreSQL is both the operational store and the initial analytical database — see
[ADR-001](adr/0001-postgresql-as-initial-database.md). Every table below carries
`tenant_id`; every query is tenant-scoped. No table has a bare, ambiguous `sales` column —
see [event-model.md](event-model.md#money-fields--no-ambiguous-sales-field) for why.

Actual migration files live in each owning service's `migrations/` directory (see
[terraform-versioning.md](terraform-versioning.md)'s sibling convention — this repo
documents the schema, it doesn't own the `.sql` files).

Each service records applied migrations in its own table through
`shop_platform/db.MigrateTable` ([ADR-0021](adr/0021-ingestor-order-lines-attribution-and-own-app.md)):
`shop_ingestor_schema_migrations` and `shop_analytics_schema_migrations` in `public`, and
`product_portfolio.schema_migrations`.

## Core commerce schema (owned by `shop_ingestor`)

```sql
CREATE TABLE tenants (
    id          TEXT PRIMARY KEY,      -- e.g. 'devmoto'
    name        TEXT NOT NULL,
    timezone    TEXT NOT NULL,         -- IANA name, e.g. 'America/New_York'
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE shopify_stores (
    id           BIGSERIAL PRIMARY KEY,
    tenant_id    TEXT NOT NULL REFERENCES tenants(id),
    shop_domain  TEXT NOT NULL UNIQUE,  -- e.g. 'devmoto.myshopify.com'
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE collective_partners (
    id            BIGSERIAL PRIMARY KEY,
    tenant_id     TEXT NOT NULL REFERENCES tenants(id),
    name          TEXT NOT NULL,        -- the tag value, e.g. 'ABC Bikes'
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, name)
);

CREATE TABLE orders (
    id                      BIGSERIAL PRIMARY KEY,
    tenant_id               TEXT NOT NULL REFERENCES tenants(id),
    shopify_order_id        TEXT NOT NULL,
    order_number            TEXT NOT NULL,

    created_at              TIMESTAMPTZ NOT NULL,  -- Shopify's created_at — see event-model.md for why this, not processed_at
    updated_at              TIMESTAMPTZ NOT NULL,
    processed_at            TIMESTAMPTZ,

    currency                TEXT NOT NULL,

    -- All money columns are NUMERIC(12,2), never FLOAT — exact decimal
    -- arithmetic matters for financial totals. shop_platform/money's
    -- Amount (int64 cents) is what the application layer uses; the DB
    -- stores the same value as a decimal for direct SQL aggregation.
    gross_sales             NUMERIC(12,2) NOT NULL,
    discounts               NUMERIC(12,2) NOT NULL DEFAULT 0,
    returns                 NUMERIC(12,2) NOT NULL DEFAULT 0,
    net_sales               NUMERIC(12,2) NOT NULL,
    shipping                NUMERIC(12,2) NOT NULL DEFAULT 0,
    tax                     NUMERIC(12,2) NOT NULL DEFAULT 0,
    total_sales             NUMERIC(12,2) NOT NULL,

    channel                 TEXT NOT NULL CHECK (channel IN ('shop', 'collective', 'unknown')),
    collective_partner_id   BIGINT REFERENCES collective_partners(id),

    financial_status        TEXT NOT NULL,
    fulfillment_status      TEXT NOT NULL,

    -- Data quality / replay support
    classification_version  INT NOT NULL DEFAULT 1,
    normalization_version   INT NOT NULL DEFAULT 1,
    source_event_id         TEXT NOT NULL,   -- the RawEnvelope.event_id that produced this row
    reconciled_at           TIMESTAMPTZ,     -- last time reconciliation confirmed this row against Shopify
    raw_metadata            JSONB NOT NULL,  -- enough of the source payload to investigate classification errors

    -- Last visit before purchase (Shopify customerJourneySummary.lastVisit), ADR-0021.
    -- Only the referrer host and landing path are kept, never query strings.
    journey_ready            BOOLEAN NOT NULL DEFAULT false,  -- Shopify finished attributing sessions
    last_visit_source        TEXT,
    last_visit_source_type   TEXT,          -- Shopify MarketingTactic
    last_visit_at            TIMESTAMPTZ,
    last_visit_referrer_host TEXT,
    last_visit_landing_path  TEXT,
    utm_source               TEXT,
    utm_medium               TEXT,
    utm_campaign             TEXT,
    utm_content              TEXT,
    utm_term                 TEXT,
    attribution_channel      TEXT NOT NULL DEFAULT 'unknown' CHECK (attribution_channel IN
        ('paid_search', 'paid_social', 'paid_other', 'organic_search', 'organic_social',
         'email', 'referral', 'direct', 'unknown')),
    attribution_version      INT NOT NULL DEFAULT 1,  -- bumped when the rules change

    UNIQUE (tenant_id, shopify_order_id)
);

CREATE INDEX idx_orders_tenant_created ON orders (tenant_id, created_at);
CREATE INDEX idx_orders_tenant_channel ON orders (tenant_id, channel, created_at);
CREATE INDEX idx_orders_tenant_attribution ON orders (tenant_id, attribution_channel, created_at);

CREATE TABLE order_line_items (
    id             BIGSERIAL PRIMARY KEY,
    order_id       BIGINT NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
    tenant_id      TEXT NOT NULL REFERENCES tenants(id),
    shopify_line_item_id TEXT NOT NULL,
    title          TEXT NOT NULL,
    quantity       INT NOT NULL,            -- ordered, including refunded and removed units
    price          NUMERIC(12,2) NOT NULL,  -- unit price before discounts

    -- ADR-0021: what was sold and what it earned. Every order upsert replaces its lines.
    variant_id       TEXT,                  -- Shopify GID; NULL when the variant was deleted
    product_id       TEXT,
    sku              TEXT,                  -- as sold
    variant_title    TEXT,
    current_quantity INT NOT NULL DEFAULT 0,           -- excluding refunded and removed units
    original_total   NUMERIC(12,2) NOT NULL DEFAULT 0, -- before discounts, all units ordered
    discounts        NUMERIC(12,2) NOT NULL DEFAULT 0, -- every allocation, order-level included
    net_sales        NUMERIC(12,2) NOT NULL DEFAULT 0, -- after all discounts, refunds excluded, before tax

    UNIQUE (order_id, shopify_line_item_id)
);

CREATE INDEX idx_order_line_items_variant ON order_line_items (tenant_id, variant_id);
CREATE INDEX idx_order_line_items_sku ON order_line_items (tenant_id, sku);
```

Query shape this schema is built for (the actual `sales.channel.breakdown` query):

```sql
SELECT
    channel,
    collective_partner_id,
    SUM(net_sales)  AS net_sales,
    SUM(total_sales) AS total_sales,
    COUNT(*)        AS order_count
FROM orders
WHERE tenant_id = $1
  AND created_at >= $2
  AND created_at <  $3
GROUP BY channel, collective_partner_id;
```

`idx_orders_tenant_channel` covers this directly. No further indexes added speculatively —
add them when a real query pattern demands it.

## Analytics schema (owned by `shop_analytics`)

```sql
CREATE TABLE job_schedules (
    id             BIGSERIAL PRIMARY KEY,
    tenant_id      TEXT NOT NULL REFERENCES tenants(id),
    job_name       TEXT NOT NULL,          -- e.g. 'sales.channel.breakdown'
    frequency      TEXT NOT NULL,          -- cron expression
    timezone       TEXT NOT NULL,
    enabled        BOOLEAN NOT NULL DEFAULT true,
    configuration  JSONB NOT NULL DEFAULT '{}',
    next_run_at    TIMESTAMPTZ,
    created_at     TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE analytics_jobs (
    id            BIGSERIAL PRIMARY KEY,
    tenant_id     TEXT NOT NULL REFERENCES tenants(id),
    job_name      TEXT NOT NULL,
    period_start  TIMESTAMPTZ NOT NULL,
    period_end    TIMESTAMPTZ NOT NULL,
    status        TEXT NOT NULL DEFAULT 'pending', -- pending | running | completed | failed
    requested_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    started_at    TIMESTAMPTZ,
    completed_at  TIMESTAMPTZ,
    error         TEXT
);

CREATE TABLE analytics_results (
    id            BIGSERIAL PRIMARY KEY,
    job_id        BIGINT NOT NULL REFERENCES analytics_jobs(id),
    tenant_id     TEXT NOT NULL REFERENCES tenants(id),
    job_name      TEXT NOT NULL,
    period_start  TIMESTAMPTZ NOT NULL,
    period_end    TIMESTAMPTZ NOT NULL,
    result        JSONB NOT NULL,     -- the structured Result (see architecture.md example)
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_analytics_results_tenant_job ON analytics_results (tenant_id, job_name, period_start);
```

## Notification schema (owned by `shop_notifier`)

```sql
CREATE TABLE notification_channels (
    id            BIGSERIAL PRIMARY KEY,
    tenant_id     TEXT NOT NULL REFERENCES tenants(id),
    channel_type  TEXT NOT NULL,   -- 'sms' | 'email' | 'slack' | ...
    configuration JSONB NOT NULL,  -- phone number, webhook URL, etc. — never a raw secret; references a Secrets Manager entry instead
    enabled       BOOLEAN NOT NULL DEFAULT true
);
```

## Product Portfolio schema (owned by `shop_product_portfolio`)

Everything lives in Postgres schema **`product_portfolio`**, including that service's own
`schema_migrations` (ADR-0017; the shared-table finding is resolved by ADR-0021). Migration
files are the source of truth: `shop_product_portfolio/migrations/`. Every table carries
`tenant_id`; there is no FK to `public.tenants` (owned by the undeployed ingestor).

| Table | Written by | Holds |
|---|---|---|
| `catalog_products`, `catalog_variants`, `catalog_inventory_items`, `catalog_locations` | sync | Projection of Shopify keyed on GIDs; exact SKU plus a comparison key; removed items marked, never deleted |
| `catalog_sku_history` | sync | Every SKU value an inventory item has carried |
| `inventory_observations` | sync | Change points per item × location × metric (`on_hand`, `available`), with source and confirmation time |
| `kit_components` | sync | Kit BOM lines from an authoritative feed only |
| `sync_runs` | sync | Run status, counts, composition availability |
| `sku_reservations` | operator (workflow 1), sync (reconciliation) | Reserved SKUs, guideline version, match to stable IDs or conflict candidates |
| `suppliers`, `supplier_inventory_items` | operator (workflow 2) | Suppliers and links to inventory item IDs |
| `audit_events` | operator writes, sync reconciliation | Who did what, when |

## Multi-tenancy

Every table above is tenant-scoped by a plain `tenant_id` foreign key column and row-level
filtering in application queries — not Postgres row-level security (RLS). RLS was
considered and deliberately skipped for the MVP: with a single Go codebase and a single
tenant today, the extra operational complexity (policies, `SET ROLE` per request, testing
the policies themselves) isn't earning its cost yet. Revisit before this platform has
external customers with direct DB access of any kind (there is currently none) — see
[ADR-007](adr/0007-multi-tenancy-from-day-one.md).
