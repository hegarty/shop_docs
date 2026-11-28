# ADR-0005: Single-node Redpanda for the MVP

## Status
Accepted (explicit, temporary tradeoff)

## Context
A production Kafka/Redpanda deployment normally runs 3+ brokers for availability. That
costs meaningfully more in compute and EBS than this single-tenant MVP's traffic justifies.

## Decision
One Redpanda broker, on a persistent EBS volume, for the MVP.

## Consequences
If the broker (or its node) is lost, ingestion and analytics stall until it's redeployed,
then reconciliation (Shopify Admin API polling with an overlap window) catches Postgres
back up to current. No permanent data loss, because Redpanda is deliberately not the
source of truth (see ADR-0002 and disaster-recovery.md) — but real downtime during the
outage window.

## Update, 2026-11-28: broker placement

A single broker makes every pod move a full ingestion outage, so *where* it runs and *what
may move it* is part of this decision, not an implementation detail. In its first days on
`eks-prod`, Karpenter consolidation moved the broker twice in ~12 hours while right-sizing
nodes (~40s of downtime each) — the outage window above, triggered by routine cost
optimisation rather than by any failure.

Decision, implemented in `eks-prod/us-east-1/eks/addons/redpanda`:
- **On-demand capacity only** (`nodeSelector: karpenter.sh/capacity-type=on-demand`). The
  cluster's NodePool prefers spot for everything else. A spot reclaim is involuntary
  (2-minute notice) and nothing in Kubernetes can block it, so the broker must never be
  scheduled there.
- **Exempt from voluntary disruption** (`karpenter.sh/do-not-disrupt: "true"` on the pod).
  Karpenter won't consolidate or drift-replace the broker's node. Cost: that node can't be
  right-sized while the broker is on it (today a `t4g.medium`, ~$0.034/hr).

Rejected: a PodDisruptionBudget. The chart's `maxUnavailable: 1` permits evicting the only
replica, and `0` would block every drain — node-group upgrades would hang until someone
deleted the pod by hand, which is worse than the problem it solves.

Alternative kept open: pinning the broker to the static system node group, outside
Karpenter entirely (no consolidation, spot, or expiry to exempt it from). Not evaluated in
detail: on-demand Karpenter capacity was chosen directly, and the static node's spare
capacity for the broker (1 core, 1500Mi) was never checked. Revisit if `do-not-disrupt`
exceptions start accumulating, or if the broker's node sitting un-right-sized becomes a
real cost.

What this does *not* change: the broker still goes down for node failures, its own
restarts, and node-group/AMI updates a human initiates. Its EBS volume is zonal, so the
broker can only ever run in that volume's AZ. The consequences above still hold.

## Revisit when
A tenant's business can't tolerate that downtime window, or a second tenant onboards with
different availability expectations. Upgrade path: 3+ broker Redpanda cluster, or migrate
to Redpanda Cloud — both are additive infrastructure changes, not an application rewrite,
since `shop_platform/redpanda` already talks to Redpanda over the standard Kafka protocol.
