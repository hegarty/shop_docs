# ADR-0014: Receive Shopify webhooks through EventBridge and SQS, not an HTTPS endpoint on EKS

## Status
Accepted (2026-11-30). Supersedes the ingress design in ADR-0003 (one NLB in front of a
Cilium Gateway API endpoint for Shopify webhooks). ADR-0003's other decisions (Cilium as
CNI, NetworkPolicy, Hubble, kube-proxy replacement) are unchanged.

## Context
The original design received webhooks over HTTPS: Internet → NLB → Cilium Gateway →
`shop_ingestor`. Two later facts break it:

1. **`eks-prod` is torn down routinely** (`eks-lifecycle down`, daily once the schedule is
   on), and the NAT gateway goes with it. An endpoint on the cluster is unreachable for
   the whole time it's down.
2. **Shopify does not wait that long.** A failed delivery is retried 8 times over about
   4 hours. After 8 consecutive failures, a subscription created through the Admin API is
   **deleted automatically** ([troubleshooting webhooks](https://shopify.dev/docs/apps/build/webhooks/troubleshooting-webhooks)).
   One older Shopify page still says 19 retries over 48 hours; either way it is far shorter
   than a teardown. Every teardown longer than the retry window would lose events and also
   remove the subscription.

The HTTPS design also needed a lot of supporting work that doesn't exist yet: Gateway API
CRDs (not installed — Cilium's Gateway support is inactive), an NLB provisioner (no AWS
Load Balancer Controller), a domain and TLS certificate, and a URL that stays stable while
the NLB is recreated on every `up`.

Shopify custom apps can deliver webhooks directly to **Amazon EventBridge** through
Shopify's native partner integration ([EventBridge delivery](https://shopify.dev/docs/apps/build/webhooks/subscribe/get-started?deliveryMethod=eventBridge)).

## Decision

```
Shopify ──native partner delivery──► EventBridge partner event bus (aws.partner/shopify.com/…)
                                        │ rule: Shopify topics this platform consumes
                                        ▼
                                     SQS queue  (14-day retention, SSE, DLQ after N receives)
                                        │
            EKS up:  shop_ingestor long-polls SQS (Pod Identity)  ── no inbound path to the cluster
                     → S3 raw archive → shopify.orders.raw → normalize → Postgres
```

- **The buffer lives outside EKS and survives every teardown.** EventBridge always accepts
  Shopify's delivery, so Shopify never sees a failure: no retries, no subscription
  deletion. SQS holds events for up to 14 days (its maximum). Anything older is recovered
  by reconciliation, which is already the backstop for missed webhooks.
- **The cluster gets no inbound internet path at all.** No NLB, no Gateway API objects, no
  load balancer controller, no domain, no TLS certificate. `shop_ingestor` only makes
  outbound calls (SQS, Shopify GraphQL, S3, Redpanda, RDS).
- **No HMAC verification on this path.** Shopify states EventBridge deliveries don't need
  it; authenticity comes from the AWS partner event source, which only Shopify can publish
  to. The `webhook_signing_secret` field is no longer required for ingestion.
- **Late and out-of-order delivery is safe**, because of ADR-0012: a webhook only means
  "this order changed", and the ingestor re-fetches its current state through GraphQL.
  Events consumed hours after a rebuild still produce correct data.
- **Idempotency is unchanged in principle.** It is still keyed on Shopify's webhook
  delivery ID, now read from the event's metadata instead of an HTTP header. SQS is
  at-least-once, so the ingestor deletes a message only after the raw event is archived
  and published.
- **AWS resources live in `eks-prod/us-east-1/workloads/commerce-intel/`** as retained
  (`foundation`) units: the partner event bus association, the EventBridge rule, the queue
  and its DLQ. The ingestor's Pod Identity policy gains `sqs:ReceiveMessage`,
  `sqs:DeleteMessage`, `sqs:ChangeMessageVisibility` and `sqs:GetQueueAttributes` on that
  queue only.

### Setup steps (done once, by the user)
1. In the custom app's settings, create the EventBridge event source (AWS account
   868150784168, `us-east-1`).
2. In AWS, the partner event source then appears as *pending*. Associate it with an event
   bus — the Terraform unit does this.
3. Create the subscriptions with the GraphQL Admin API (`webhookSubscriptionCreate`, with
   the EventBridge ARN as the destination) — run by the user, as before.

## Alternatives considered
- **HTTPS endpoint on EKS (NLB + Cilium Gateway)** — the previous design. Rejected: it
  can't survive teardowns longer than Shopify's retry window, and it needs the most
  supporting infrastructure.
- **Amazon MSK as the buffer.** Rejected: Shopify can't write to Kafka, so an HTTPS front
  door plus a producer would still be needed. It would also cost $65+/month (smallest
  provisioned cluster) or several hundred (Serverless) to hold one store's events for a few
  hours, and it duplicates Redpanda.
- **API Gateway (HTTP API) → SQS, no Lambda.** A good fallback if EventBridge delivery
  isn't available: a fixed public URL that doesn't depend on the cluster. Not chosen
  because native EventBridge delivery removes the public endpoint, the HMAC handling, and
  the need to store raw bodies unchanged for verification at consume time.
- **Google Pub/Sub delivery**, which Shopify also supports: rejected to keep the platform in
  one cloud.

## Consequences
- The NLB line (~$16–18/month) leaves the cost model. EventBridge and SQS cost cents a
  month at this volume.
- `shop_ingestor`'s HTTP webhook receiver is replaced by an SQS consumer. The rest of its
  pipeline (raw archive, publish, normalize, upsert) is unchanged. Its HMAC code and the
  related metrics go away for this path.
- The Flux teardown TODO in ADR-0013 (prune app load balancers before Flux is removed) is
  no longer on the critical path: no app plans a load balancer. It is still required if
  one is ever added.
- **New failure mode: consumer lag.** While the cluster is down, events accumulate. Alert
  on queue age (`ApproximateAgeOfOldestMessage`) approaching the retention limit, and on
  any message in the DLQ.
- Webhook events now arrive in one batch after each `up` instead of in real time. That's
  fine for Phase 1's scheduled reporting. Real-time consumers (Milestone 5) only get
  real-time data while the cluster is up.
