# Deployment Runbook

Every command below that creates or modifies real AWS/GitHub/Kubernetes state is meant to
be run **by you**, reviewed before running. Nothing here is automated end-to-end on
purpose.

**Status (2026-11-29)**: steps 1–3 are done and now run through `eks-lifecycle`. Step 4
is half done (the Shopify and SMS secrets are still empty). Steps 5–7 haven't happened —
no application has been deployed yet.

## 1–3. Infrastructure: remote state, module tags, `eks-prod` apply — done

The one-time bootstrap (remote state, module tags) is done, and `eks-prod` is no longer
applied unit by unit by hand. [`hegarty/eks-lifecycle`](https://github.com/hegarty/eks-lifecycle)
owns ordering and the full bring-up/teardown, from a laptop or via the
`eks-lifecycle-up`/`-down` CodePipelines:

```bash
aws codepipeline start-pipeline-execution --name eks-lifecycle-up
# or, from a checkout of hegarty/eks-lifecycle:
./eks-lifecycle doctor && ./eks-lifecycle plan up && ./eks-lifecycle up --plan <dir>
```

See `eks-prod/SESSION.md` (teardown/rebuild rules, what is retained) and
`eks-lifecycle/README.md`. The commerce-intel AWS resources (RDS, S3 raw archive, ECR,
secrets, Pod Identity, budgets) are in `eks-prod/us-east-1/workloads/commerce-intel/` and
are retained across `down`. Module versioning rules still apply — tag a module before the
`eks-prod` change that consumes it merges (`terraform-versioning.md`).

## 4. Populate secrets out-of-band

The `secrets/*` units create empty Secrets Manager shells, filled by the owner, never
through Claude. `shop_ingestor` reads its own Shopify app's client credentials (ADR-0021;
populated 2026-12-28); it exchanges them for short-lived tokens itself. The app needs
`read_orders` and `read_products`, Level 1 protected customer data and Read all orders,
and must be installed on the store with its current scopes approved:

```bash
aws secretsmanager put-secret-value \
  --secret-id commerce-intel/shopify/devmoto/ingestor \
  --secret-string '{"client_id":"...","client_secret":"..."}'

aws secretsmanager put-secret-value \
  --secret-id commerce-intel/sms-provider \
  --secret-string '{"api_key":"..."}'
```

The Grafana admin credential no longer needs a manual step: `eks-prod`'s
`addons/observability_namespace` re-creates `grafana-admin-credentials` from Secrets
Manager `eks-prod/grafana-admin` on every `up`. Change the password there, not in-cluster.

## 5. Deploy the application services

Not implemented yet. Decided 2026-11-29: apps are deployed by **GitOps (Flux)**, installed
as an `eks-prod` platform add-on, not by `eks-lifecycle` and not by hand-run `helm`
commands. Flux re-syncs the apps from Git after every cluster rebuild, and app CI only
pushes an image to ECR and changes Git. See `eks-lifecycle/ADR.md`, "Update: application
deployment moves out". This section will describe the Flux layout and image flow once
they exist. Whatever gets built must not need any manual in-cluster step, since
`eks-lifecycle down` deletes everything in-cluster.

## 6. Connect Shopify webhooks (EventBridge → SQS)

Webhooks are delivered by Shopify to Amazon EventBridge and buffered in SQS
([ADR-0014](adr/0014-shopify-webhooks-via-eventbridge-and-sqs.md)); there is no HTTPS
endpoint. All three steps are run by you:

1. In the custom app's settings, create the EventBridge event source for account
   868150784168, `us-east-1`.
2. Apply the `eks-prod` EventBridge/SQS units, which associate the (pending) partner event
   source with an event bus and route it to the queue.
3. Create the subscriptions with the GraphQL Admin API (`webhookSubscriptionCreate`, with
   the EventBridge ARN as the destination).

Unlike an HTTPS endpoint, this can be done before `shop_ingestor` is deployed: events wait
in SQS (up to 14 days) until it starts consuming.

## 7. Verify

```bash
kubectl get pods -A
# shop_ingestor's reconciler (CronJob; the webhook receiver is not deployed yet):
kubectl -n commerce-intel get cronjob shop-ingestor-reconcile
kubectl -n commerce-intel create job --from=cronjob/shop-ingestor-reconcile reconcile-now
kubectl -n commerce-intel logs -f job/reconcile-now -c reconcile
# confirm Grafana dashboards show data after a test order
```
