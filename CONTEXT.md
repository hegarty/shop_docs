# Platform context: start here

The shared starting point for every Claude session on the commerce-intel platform,
whatever repository it works in. Read this first, then [`docs/agent-topology.md`](docs/agent-topology.md)
to find your role, then that repository's own start-here files.

A service repository's `CLAUDE.md` pulls this file in with `@../shop_docs/CONTEXT.md`, so
a session started there gets the wider system before it narrows to its own work.

## What this is
- **commerce-intel:** a Shopify sales and operations platform for one tenant today
  (DevMoto, `devmoto`), built to become multi-tenant.
- **Shopify is the system of record** for products, prices and orders. The platform reads
  it and never writes to it.
- **The services run on the shared `eks-prod` cluster** (AWS account 868150784168,
  us-east-1). Production apps are in namespace `commerce-intel`, staging in
  `devmoto-staging`. Flux syncs both from `eks-prod-gitops`.
- **Operators sign in through Keycloak** (`auth.devmoto.us`). The operator app is
  `app.devmoto.us` (staging: `app.staging.devmoto.us`).

## Where the current state is
| What | Where |
|---|---|
| Live status, open gaps, latest updates | [`SESSION.md`](SESSION.md) |
| Who owns what, write surfaces, hand-offs | [`docs/agent-topology.md`](docs/agent-topology.md) |
| Platform decisions | [`docs/adr/`](docs/adr/README.md) |
| How it runs and is deployed | [`docs/architecture.md`](docs/architecture.md), [`docs/deployment.md`](docs/deployment.md) |
| A service's own state and decisions | that repository's `SESSION.md`, `docs/adr/` (or `ADR.md`) |
| Plans not yet decided | [`docs/plans/`](docs/plans/) (API and app front end: accepted 2026-12-30, ADR-0022) |

Each repository's `SESSION.md` is the truth for that repository. This file and
`SESSION.md` here summarize across them and must not contradict them.

## Rules for every session (from the owner)
- **Never write to Shopify.** Every Shopify app the platform uses is read-only, enforced in
  code and by tests.
- **Nothing that changes live systems happens without the owner's explicit approval for
  that change:** applying infrastructure, merging a promotion, deleting anything. An
  approval covers that one change; it doesn't carry over to the next.
- **Agents prepare; the owner decides.** Agents write code and docs, open PRs, validate
  and plan. Infrastructure applies run through `eks-lifecycle`, started by the owner.
- **Never destroy a Secrets Manager secret.** Any new durable unit in eks-prod (secret,
  ECR, S3, RDS) gets its `eks-lifecycle` retain entry in the same change.
- **Never read secret values.** Describe secrets; don't fetch them into the terminal.
- **Public repositories:** no store data, secrets or credentials in any commit.
- **Tenant-scoped:** every table, event and query carries the tenant (ADR-0007).
- **Verify before claiming:** run the repository's verification (`make verify`, `make ci`)
  and record the result in its `SESSION.md`.
- **Decisions are written down:** a durable decision is an ADR, or an amendment to one.
  Owner rules for invoices are listed in shop_product_portfolio
  `docs/extraction-rules.md`.

## How work flows
```
change → PR (CI: build, tests, trufflehog required) → merge (owner approves)
  → release job pushes an image v<date>-<sha12> to ECR
  → promotion PR in eks-prod-gitops pins tag + digest: staging first, then production
  → Flux applies → verify (health, postdeploy suite, live smoke, logs)
  → record the rollout in the repository's SESSION.md
```

## How to start a focused session
1. Start Claude in the repository you will change. Its `CLAUDE.md` imports this file.
2. Name the role from [`docs/agent-topology.md`](docs/agent-topology.md) and stay inside
   its write surface.
3. Read that role's start-here files, then do the one task.
4. Anything outside the role's write surface goes to the owning agent as a hand-off: a PR
   or an issue in that repository, or a note in its `SESSION.md`. Never edit around it.
5. At the end, update the repository's `SESSION.md`. Update this file or the topology
   only when the platform-wide picture changes.
