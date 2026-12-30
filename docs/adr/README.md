# Architecture Decision Records

Lightweight ADRs for decisions worth remembering the reasoning behind, not a record of
every choice made.

- [0001 - PostgreSQL as initial database](0001-postgresql-as-initial-database.md)
- [0002 - Redpanda as event bus](0002-redpanda-as-event-bus.md)
- [0003 - Cilium networking](0003-cilium-networking.md)
- [0004 - Single, shared EKS cluster](0004-single-eks-cluster.md)
- [0005 - Single-node Redpanda MVP](0005-single-node-redpanda-mvp.md)
- [0006 - Single-AZ RDS MVP](0006-single-az-rds-mvp.md)
- [0007 - Multi-tenancy from day one](0007-multi-tenancy-from-day-one.md)
- [0008 - Generic analytics worker framework](0008-generic-analytics-worker-framework.md)
- [0009 - OpenTelemetry observability](0009-opentelemetry-observability.md)
- [0010 - Terraform module semantic versioning](0010-terraform-module-versioning.md)
- [0011 - GitHub repository governance via policy-as-code](0011-github-repo-governance-via-policy-as-code.md)
- [0012 - Treat Shopify webhooks as change notifications](0012-webhook-as-change-notification.md)
- [0013 - GitOps app deployment with Flux (credential-free Git path)](0013-gitops-app-deployment-with-flux.md)
- [0014 - Shopify webhooks via EventBridge and SQS (supersedes ADR-0003 ingress)](0014-shopify-webhooks-via-eventbridge-and-sqs.md)
- [0015 - Daily product and inventory backups, outside EKS](0015-daily-shopify-backups.md)
- [0016 - Real-time catalog, inventory and customer ingestion](0016-real-time-catalog-inventory-and-customer-ingestion.md)
- [0017 - Product Portfolio service](0017-product-portfolio-service.md)
- [0018 - Versioned SKU guideline; tools gate on its ambiguities](0018-versioned-sku-guideline.md)
- [0019 - Keycloak as the DevMoto identity provider, runtime-independent (partly supersedes ADR-0014 ingress)](0019-keycloak-identity-provider.md)
- [0020 - Product cost intelligence lives in Product Portfolio](0020-cost-intelligence-in-product-portfolio.md)
- [0021 - Ingestor order lines, last-visit attribution, own Shopify app and per-service migration tables](0021-ingestor-order-lines-attribution-and-own-app.md)
- [0022 - Advertising service, Google Ads MVP (create paused, read reports)](0022-advertising-service-google-ads-mvp.md)
