# ADR-0013: Deploy applications by GitOps (Flux) from a credential-free Git path

## Status
Accepted (2026-11-30). Builds on `eks-lifecycle`'s `ADR.md`, "Update, 2026-11-29:
application deployment moves out", which chose Flux; this ADR records how Flux is
installed, where the desired state lives, and how images get from CI to the cluster.

## Context
`eks-prod` is rebuilt routinely: `eks-lifecycle down`/`up` (or its CodePipelines) destroys
everything in-cluster and recreates it with no manual steps. The three application
services (`shop_ingestor`, `shop_analytics`, `shop_notifier`) have never been deployed.
They need a deploy path that:

1. **Recovers by itself after every `up`** — no human re-deploys after a rebuild.
2. **Is separate from the platform's blast radius.** `eks-prod`'s `main` is applied by a
   runner with near-admin AWS rights, and an app release must not go through that path.
3. **Has no secrets in the cluster's Git path** — a hard security requirement. Nothing in
   the cluster can write to Git, and nothing the cluster reads from Git needs a credential.
   A cluster compromise must not give an attacker a way to change what the cluster
   deploys, and a Git read credential must never exist to leak.

## Decision

### Where things live

| Repo | Role |
|---|---|
| `hegarty/eks-prod` | Installs Flux as platform add-ons (`us-east-1/eks/addons/flux_operator`, `us-east-1/eks/addons/flux`). Also holds every per-app **AWS** resource (Pod Identity, RDS, S3, ECR, secrets), as today. |
| `hegarty/eks-prod-gitops` (new, public) | The cluster's desired application state: Kustomize manifests and the pinned image of each app. Flux syncs `clusters/eks-prod`. Cluster-scoped, not commerce-intel-scoped, because `eks-prod` is a shared cluster (ADR-0004). |
| `hegarty/shop_*` | Code, Dockerfile and CI. No Kubernetes manifests and no cluster credentials. |

`eks-prod-gitops` is governed like every other repo (ADR-0011): PR required, signed
commits, linear history, `trufflehog` required, plus a `validate` check (`kustomize build`
+ `kubeconform`) required on every PR — `main` of this repo is what the cluster runs.

### How Flux is installed
- **Flux Operator** (`flux-operator` Helm chart) plus one `FluxInstance` (`flux-instance`
  chart), both through the existing `eks/addons/helm` module — no new Terraform module.
  Versions are pinned exactly (operator `0.62.1`; Flux distribution `2.10.0`, compatible
  with k8s 1.37), including the operator's manifests artifact, never `:latest`.
- **Components: `source-controller` and `kustomize-controller` only.**
  `image-reflector-controller` and `image-automation-controller` are deliberately not
  installed: with no controller able to write to Git, Flux cannot change its own desired
  state. `helm-controller` (Kustomize is enough for now) and `notification-controller`
  (no inbound webhook receivers) are left out too, to keep the attack surface small.
- **Sync source: `https://github.com/hegarty/eks-prod-gitops`, branch `main`, path
  `clusters/eks-prod`, every 1 minute, no `pullSecret`.** The repo is public, so polling
  needs no credential and no inbound webhook. That is the "no secrets in the Git path"
  property, by construction rather than by policy.
- Flux needs no AWS access: images are pulled by the kubelet using the node role, and the
  apps get their own AWS credentials through Pod Identity.

### How application secrets are handled
Nothing secret goes in `eks-prod-gitops` in any form — not plaintext, not SOPS, not
Sealed Secrets. Apps read Secrets Manager at runtime through their existing Pod Identity
roles (e.g. `shop-ingestor` has `GetSecretValue` on the Shopify and DB secrets only). Git
holds only references such as a secret's name, never a value.

### CI: GitHub Actions, authenticated to AWS by OIDC
App CI stays on **GitHub Actions** (where build, lint, test, govulncheck and Trivy already
run), not an AWS-native CodeBuild/CodePipeline:

- On merge to `main`, the workflow builds the image, scans it (Trivy, failing on
  CRITICAL/HIGH as today), and pushes it to `commerce-intel/shop-<app>` in ECR.
- AWS authentication is **GitHub OIDC → `sts:AssumeRoleWithWebIdentity`**, so there are no
  long-lived AWS keys. Each app gets its own role whose trust policy is pinned to
  `repo:hegarty/shop_<app>:ref:refs/heads/main` and whose only permissions are pushing to
  its own ECR repository. **Amended 2026-12-06:** the OIDC provider is account-wide, so it
  lives in `eks-prod` `us-east-1/account/github_oidc` (module `github_oidc/provider`, next
  to `account/service_linked_roles`); the per-app roles live in
  `workloads/commerce-intel/github_push/<app>` (module `github_oidc/role`, whose trust
  requires the audience and pins exact subjects — wildcards are rejected). All are
  retained (`foundation`) units. This is CI identity (machines → AWS) and is kept apart
  from any user SSO (people → apps).
  **Amended 2026-12-07:** the OIDC provider is **applied by a human** (owner's SSO admin
  credentials, once). The `eks-lifecycle` platform role explicitly denies identity-plane
  changes, including `iam:CreateOpenIDConnectProvider`, so automation can never add a
  new way into the account; the first pipeline `up` after the provider merged failed on
  exactly that deny. Once applied, the pipeline only plans it. The push roles are ordinary
  IAM roles and are applied by the pipeline as usual.
  **Amended 2026-12-08 (first release, Product Portfolio):** (1) Pin the subject in the
  form the repo actually sends. Repos with GitHub's immutable subject
  (`gh api repos/OWNER/REPO/actions/oidc/customization/sub` → `use_immutable_subject:
  true`) send `repo:OWNER@OWNER_ID/REPO@REPO_ID:ref:refs/heads/main`; `github_oidc/role`
  ≥ v1.1.0 accepts it, and the numeric IDs also stop a renamed or re-created repo from
  matching. (2) eks-prod nodes are **arm64 only**, so the release job builds on an arm64
  runner and fails unless the image is `linux/arm64`. (3) Images must set a numeric
  `USER`: the manifests' `runAsNonRoot` can't verify a named one.
- ECR repos are already `IMMUTABLE` with scan-on-push, so a tag can never be silently
  repointed. The GitOps repo still pins **tag + digest** (`image@sha256:…`).

Why not AWS-native: CodeBuild would need an AWS CodeConnections GitHub App with read/write
access to the repositories — a broader, longer-lived standing credential than OIDC's
per-job tokens — and would duplicate CI that already exists and is governed in GitHub.
CodePipeline stays the right tool for `eks-lifecycle`, whose work is inside AWS with admin
rights. Building a public repo's image is not that.

### Promotion: how a new image gets into the GitOps repo
The rule: **no long-lived credential that can write to `eks-prod-gitops` exists anywhere
except a human's own GitHub session.** App CI never gets a token for it.

- **Now:** promotion is a human PR to `eks-prod-gitops` changing one image reference
  (tag + digest). A helper script resolves the digest from ECR. Merging the PR is the
  deploy approval; reverting it is the rollback.
- **Later, if manual bumps become friction:** a workflow *inside* `eks-prod-gitops` (on a
  schedule plus `workflow_dispatch`) reads ECR through an OIDC **read-only** role and
  opens the bump PR with that repo's own ephemeral `GITHUB_TOKEN`. That keeps zero stored
  secrets. Known catch: a PR created with `GITHUB_TOKEN` doesn't trigger `pull_request`
  workflows, so the required checks have to be started with `workflow_dispatch` (which
  `GITHUB_TOKEN` *may* trigger) on the bump branch. Commits made through the GitHub API are
  GitHub-signed, which satisfies the signed-commits rule.

### Lifecycle integration
- **`up`:** `eks-lifecycle` installs the operator and the `FluxInstance`; the chart's
  health-check job gates readiness until Flux is up and has synced. The pipeline's AppsUp
  stage changes from placeholder to waiting until every app Kustomization is Ready.
- **`down`:** before the Flux units are destroyed, the app Kustomizations must be deleted
  with `prune: true` and waited on, so Flux removes everything it created — especially
  anything that owns an AWS load balancer (the Shopify webhook's Gateway). Deleting a
  `FluxInstance` uninstalls Flux **without** deleting what it deployed, so skipping this
  would orphan the load balancers and block the network teardown. This must run inside
  `eks-lifecycle`'s own teardown (not only the pipeline's AppsDown stage), so a laptop
  `down` gets it too. Required before the first app that creates a load balancer is merged.

## Alternatives considered
- **`flux bootstrap`**: rejected — it commits Flux's own manifests to Git and installs a
  deploy key (a Git credential in the cluster), and it would make Flux's install depend on
  a Git write during every rebuild. Installing via Helm from `eks-prod` keeps the platform
  layer owned by `eks-lifecycle` and the cluster read-only toward Git.
- **Manifests inside `eks-prod`**: rejected — app releases would land in a repo whose
  `main` is applied with near-admin rights.
- **Manifests inside each app repo**: rejected — no single view of what runs on the
  cluster, three sync sources, and CI committing to its own repo invites build loops.
- **Flux image automation**: rejected — requires a Git write credential in the cluster,
  violating the core requirement.
- **CI opening PRs with a stored GitHub App key or PAT**: rejected for now — it works, but
  it is a long-lived credential that can write the cluster's desired state, kept in three
  repos' Actions secrets.
- **Helm charts per app**: deferred — charts would need publishing (and Flux would then
  need registry auth). Kustomize from public Git needs no credential at all. Revisit if
  the number of services makes duplication painful.

## Consequences
- Deploying is a merged PR; rolling back is a revert. The cluster recovers its apps after
  every rebuild with no human step.
- **The GitOps repo is public, so its contents are public.** Manifests may name AWS
  account IDs, ARNs and hostnames (already true of `eks-prod`), but never secrets — the
  `trufflehog` + `validate` checks and review are the guard.
- **ECR lifecycle must never expire a deployed image**, or the next rebuild can't pull it.
  The current policy keeps the last 10 `v`-prefixed tags and expires untagged images after
  7 days. CI tags must be `v`-prefixed, and pinning by digest only works while the tag
  that holds that digest survives.
- Flux polls GitHub over the NAT gateway every minute — negligible traffic. A GitHub
  outage delays deploys; it doesn't affect running apps.
- Prerequisites: ~~the GitHub OIDC provider~~ (applied 2026-12-07); push role and CI
  release job — done for Product Portfolio (2026-12-08), still to do for the other apps;
  `eks-lifecycle` `up` now waits for every Flux Kustomization (eks-lifecycle #18); the
  `down` teardown step above (suspend, prune, wait for load balancers) is still to build,
  and required before the first app that owns a load balancer.
