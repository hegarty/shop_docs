# ADR-0019: Keycloak as the DevMoto identity provider, runtime-independent

## Status
**Accepted (2026-12-13).** Proposed 2026-12-08. Staging passed `make verify-postdeploy`
(22/22) on 2026-12-13 against `https://auth.staging.devmoto.us` and
`https://app.staging.devmoto.us`. Production went live on 2026-12-14: Keycloak at
`https://auth.devmoto.us` and the app signing in through it at `https://app.devmoto.us`.
*Amended 2026-12-14:* every hostname answers only an owner-maintained source allow-list
(see "Source allow-list"). *Amended 2026-12-30:* API clients for ADR-0022 (see the amendment). See "Rollout status" at the end, and "Amendments from the
rollout" for what changed from the proposal.

This ADR **partly supersedes ADR-0014**, which says the cluster has "no inbound internet
path at all". This ADR adds exactly one: a Terraform-owned ALB that routes only the
paths listed below. ADR-0014's webhook decision (EventBridge + SQS) is unchanged.

## Context
The DevMoto web app (`shop_product_portfolio`) is reachable only through `kubectl
port-forward` today, in single-operator mode (its ADR 0003). Users now need to reach it
from phones and laptops. We want invite-only access with passkeys and no passwords, and
we want to be able to open public registration later. The identity provider must be
open source (upstream Keycloak). It runs on the shared `eks-prod` cluster now and
probably on ECS Fargate later. An EKS rebuild (`eks-lifecycle down`/`up` is routine) or
a Fargate cutover must keep every account and passkey working.

Facts found while preparing this (2026-12-08):

- **Cluster:** `eks-prod` is in account 868150784168, `us-east-1`, Kubernetes 1.37. Nodes
  are Graviton (arm64), in two AZs. Cilium runs in VXLAN overlay, so pod IPs are not
  VPC-routable and the control plane cannot reach pod-IP webhooks.
- **Ingress:** there is none. No ingress controller, no AWS Load Balancer Controller and
  no external-dns. Cilium Gateway API is enabled but unused.
- **DNS:** `devmoto.us` is registered at Gandi and delegated to Route 53. The hosted
  zone (`Z01087331AJV5PD2TAFOC`) is in the **organization management account**
  (907815944224), edited by hand, and not in IaC. The apex points at Shopify and MX is
  Google Workspace. Confirmed 2026-12-08.
- **Deployment:** Flux syncs public `eks-prod-gitops`. That repo may contain no Secret
  objects of any kind and no `secretRef`. Apps read Secrets Manager through Pod Identity.
- **Database:** RDS `commerce-intel`, checked live with `rds-preflight.sh` on
  2026-12-08:
  - PostgreSQL **16.13**, `db.t4g.micro`, gp3 20 GiB, encrypted (KMS), not public;
  - 7-day automated backups with PITR, deletion protection on, single-AZ in
    us-east-1a (ADR-0006);
  - default parameter group with `rds.force_ssl=1`; server CA `rds-ca-rsa2048-g1`;
  - over 14 days: peak **1** connection, CPU about 4% (peak 43% at creation), CPU
    credits at the 288 maximum since 2026-11-29, minimum free memory about 135 MiB.

  The security group admits the whole VPC CIDR on 5432.
- **SES** in 868150784168 is in the **sandbox** (production access false, 200 per day)
  with no identities.

## Decision

### Repository ownership

| Repository | Owns |
|---|---|
| `shop_keycloak` (new) | Realm, client, role, group and flow configuration as code (`config/realms/<env>/`). The reconciler image (keycloak-config-cli plus that configuration; its digest *is* the configuration revision). The optimized Keycloak image. The secret launcher. The Go post-deploy suite. Fixture provisioning. Runbooks. |
| `eks-prod-gitops` | `apps/keycloak/{base,prod,staging}`, `apps/devmoto-staging`, and the prepared production app OIDC component. Promotion is a human PR that pins tag **and** digest (ADR-0013). |
| `eks-prod` | `workloads/identity/`: the ACM certificate, the edge (ALB), SES (each outputting the DNS records to add by hand), Secrets Manager shells, Pod Identity roles, ECR, and GitHub OIDC roles. Also the cluster-scoped AWS Load Balancer Controller and the ALB→NodePort security-group rule. Includes the database bootstrap and secret-population scripts. |
| `terraform` | New modules `edge/public_alb`, `ses/domain_identity`, `networking/sg_ingress_rules` and `acm/dns_certificate` (tag `v1.0.0` before `eks-prod` consumes them, ADR-0010). |
| `eks-lifecycle` | Retain flags for every identity unit, and ordering (controller → Flux). |
| `shop_product_portfolio` | `AUTH_MODE=oidc`: callback and logout, server-side sessions, authorization (its ADR 0008). |

### Runtime: upstream Keycloak 26.8.2 on `eks-prod`
- Image: `quay.io/keycloak/keycloak:26.8.2` pinned by digest. It is built optimized
  (`kc.sh build`: postgres, health, metrics, impersonation disabled), with the RDS CA
  bundle (checksum-pinned) and `kc-launch` added. It starts with `start --optimized`.
- **Isolation on the shared cluster.** Each environment gets its own namespace
  (`keycloak`, `keycloak-staging`) with Pod Security `restricted`. Pods run non-root,
  read-only root filesystem, all capabilities dropped. No service-account token is
  mounted, because jdbc-ping needs no Kubernetes API. Each environment has its own Pod
  Identity roles that can read only `keycloak/<env>/*`. CiliumNetworkPolicies put each
  namespace in default-deny, then allow:
  - ingress: 8080 from the ALB path, the reconciler, and peers on 7800/57800;
    9000 from Prometheus;
  - egress: DNS, RDS subnets on 5432, the Pod Identity agent, and by name only
    `secretsmanager.us-east-1.amazonaws.com` and `email-smtp.us-east-1.amazonaws.com`.
- **Production:** two replicas spread across both AZs (`DoNotSchedule`), PDB
  `minAvailable: 1`. Probes on the management port: startup `/health/started` (up to
  5 min for first-start migrations), readiness `/health/ready`, liveness `/health/live`.
  A `preStop` sleep and a 60 s grace period give graceful termination. Requests and
  limits are 250m/1Gi and 1.5Gi.
- **Clustering:** Infinispan with the `jdbc-ping` stack. Discovery goes through the
  database, so it doesn't depend on Kubernetes DNS or RBAC, and works unchanged on
  Fargate. Verified locally with two nodes (`scripts/local-smoke.sh`).
- **Observability:** JSON logs go to the existing collectors, and metrics are scraped
  through a ServiceMonitor.

### Public exposure: a Terraform-owned edge that follows the cluster
One internet-facing ALB, `devmoto-edge`, with one ACM certificate and Route 53 aliases,
in `eks-prod/us-east-1/workloads/identity/edge`. *Amended 2026-12-13:* it is
**ephemeral**: `eks-lifecycle up` creates it and `down` destroys it, so it costs nothing
while the cluster is down. `workloads/identity/dns` points the four hostnames at
whichever ALB exists (see the amendment below). The hostnames never change; only the ALB
behind them does. Workloads attach to its target groups by name, using the AWS Load Balancer
Controller's TargetGroupBinding with `instance` targets on a NodePort (pod IPs aren't
routable).

- **Allow-list routing.** `auth.<env>` forwards only `/realms/devmoto/*` and
  `/resources/*`. `app.<env>` forwards everything to the app, which enforces sign-in
  itself. Everything else gets a fixed 404 from the ALB itself: `/admin`,
  `/realms/master`, `/metrics`, `/health`, and the management port (never listened
  on). Dot-segment paths (`/..`) are refused by an ALB rule. Encoded and other
  normalizable forms (`%`, `;`, `\`) are refused by a regional WAF web ACL
  (`devmoto-edge-paths`) on the `auth.*` hosts, because ALB path patterns cannot express
  `%` or `;`, ALB matches raw paths, and Keycloak normalizes them. The post-deploy suite
  probes these forms.
- **The controller is TargetGroupBinding-only.** Its IAM policy can describe resources
  and register/deregister targets on the edge's target groups, nothing more. No Service
  or Ingress on the shared cluster can create another public load balancer through it.
  Its webhooks run on the host network (port 10261), the same constraint as cert-manager.
- **Why not Cilium Gateway with cert-manager and Let's Encrypt?** Routine rebuilds would
  re-issue certificates and hit Let's Encrypt's duplicate-certificate limits. A Gateway
  `LoadBalancer` Service would also create and destroy the load balancer and its DNS
  with the cluster. That makes the issuer depend on the runtime, which is exactly what
  this ADR avoids.
- **Admin and management access is private.** The admin console is served only at
  `KC_HOSTNAME_ADMIN=http://localhost:8080`, through `kubectl port-forward`, which needs
  an SSO session and a cluster access entry. The `master` realm's `frontendUrl` is also
  `http://localhost:8080`, so its issuer, login pages and the console's sign-in stay on
  that private path (otherwise the console signs in against the public hostname, which
  404s `/realms/master`). The reconciler uses the in-cluster Service.
- **The VPC's public path is retained.** `eks-lifecycle down` keeps the internet
  gateway and public route (free). This was first needed when the ALB was retained (its
  public addresses blocked detaching the gateway); it is kept because it costs nothing.
  NAT stays disposable.

### DNS: records added by hand to the existing zone
The DevMoto records go into the management account's `devmoto.us` zone **by hand**,
the same way that zone is already maintained. No automation in eks-prod gets any access
to the management account, and the apex, MX and Google Workspace records are never
touched. eks-prod Terraform creates the AWS side and outputs exactly what to add:

- `workloads/identity/certificate` (retained): the ACM certificate. It outputs
  `validation_records`, four CNAMEs that stay in place so ACM renews automatically.
- `workloads/identity/edge` (retained): the ALB. It outputs `dns_records`, one record
  per hostname: a CNAME to the ALB DNS name, or an alias A record (zone `Z35SXDOTRQ7X7K`).
- `workloads/identity/ses` (retained): it outputs `dns_records`, three DKIM CNAMEs
  plus MX and SPF TXT for `mail.auth.devmoto.us`.

About eleven records, added once. *Amended 2026-12-13:* the four hostname records are no
longer hand-added CNAMEs: `workloads/identity/dns` manages them as alias A records,
because the ALB is now recreated on every `up`. Everything else (ACM validation, SES)
stays hand-added and never changes with rebuilds.

Rejected alternatives:
- **A cross-account role into the management account for Terraform.** It would put
  routine eks-prod applies, which run with near-admin rights in CodeBuild, inside the
  organization's most privileged account.
- **Delegated subdomain zones in eks-prod.** These would be automated after three NS
  records, but they add zones to own and retain. The owner prefers to keep all
  `devmoto.us` records in one hand-managed zone.

Invitation and recovery email is sent from `no-reply@auth.devmoto.us` in both
environments; staging is marked "(staging)" in the display name.

### Hostnames

| Environment | Keycloak / issuer | WebAuthn RP ID | App | Callback |
|---|---|---|---|---|
| prod | `https://auth.devmoto.us/realms/devmoto` | `auth.devmoto.us` | `https://app.devmoto.us` | `https://app.devmoto.us/auth/callback` |
| staging | `https://auth.staging.devmoto.us/realms/devmoto` | `auth.staging.devmoto.us` | `https://app.staging.devmoto.us` | `https://app.staging.devmoto.us/auth/callback` |

These are the proposed values; neither the platform nor the app had an assignment. The
issuer and the callback are on distinct hosts. Post-logout redirects are exactly
`/auth/logged-out` on the app host. A staging RP ID is not a suffix of production's, so
passkeys can never cross environments. **The RP ID is permanent**: changing it orphans
every enrolled passkey. It stays `auth.devmoto.us` through any runtime move.

### Database: shared RDS `commerce-intel`, dedicated database and role per environment
- `keycloak` (prod), `keycloak_staging`, and `portfolio_staging` (the staging app). Each
  is owned by its own role, created with `LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE
  NOREPLICATION NOBYPASSRLS NOINHERIT` and a connection limit (30/20/10). Owning its
  database lets Keycloak run its schema migrations without elevated rights. `CONNECT`
  and `TEMPORARY` are revoked from `PUBLIC`, so no other role can connect.
  `scripts/keycloak/db-bootstrap.sh` does this. Its SQL was tested against PostgreSQL 16.
- **Verified TLS:** Keycloak connects with `db-tls-mode=verify-server` against the RDS CA
  bundle.
- **Network restriction with existing controls.** The RDS security group admits the
  VPC CIDR. Pod traffic is SNATed to node IPs, so no security group can tell Keycloak
  pods from other pods. Access is restricted instead by:
  - credentials only Keycloak's Pod Identity role can read;
  - database-level `CONNECT` limited to the owner;
  - Cilium egress policy, so only selected pods are allowed out to the RDS subnets.

  A per-workload security group would need SecurityGroupPolicy (VPC CNI); Cilium
  overlay doesn't offer that.
- **Version:** PostgreSQL 16.13 is in Keycloak 26.8's supported range (14.x–18.x).
  Server-side TLS is already enforced (`rds.force_ssl=1`).
- **Trade-offs of sharing, accepted for now:**
  - Shared blast radius: an outage, maintenance window, major upgrade or noisy neighbour
    on `commerce-intel` also stops sign-in.
  - Single-AZ (ADR-0006), so an AZ loss stops sign-in until RDS recovers.
  - Capacity is small but adequate today. Keycloak adds at most 30 connections (prod
    2×10, staging 2×5) against roughly 80–90 on `db.t4g.micro`, with a current peak of 1.
    Burstable CPU credits are shared: watch `CPUCreditBalance` and `FreeableMemory`
    (minimum about 135 MiB) once Keycloak runs.
  - Restores are instance-wide (see lifecycle).

  Revisit (dedicated instance, or Multi-AZ) when any of these happens:
  - `rds-preflight.sh` shows peak connections + 30 near the limit;
  - CPU credits run low;
  - sign-in needs an availability target the shop's database doesn't have.

  RDS-wide settings (class, parameter group, `rds.force_ssl`, Multi-AZ) are not changed
  by this work.

### Secrets
- **Where values live.** Every secret is a Secrets Manager shell created by Terraform
  with no value. Values are generated and written out-of-band by scripts, so they never
  appear in Git, Terraform state, Kubernetes objects, images or logs:
  - database credentials: `db-bootstrap.sh`;
  - client secrets, the bootstrap admin and session keys: `populate-secrets.sh`;
  - the SES SMTP password, derived from an IAM key made outside Terraform:
    `ses-smtp-credentials.sh`;
  - the staging fixture: `shop_keycloak cmd/fixture`.
- **Database password handling.** It is sent to PostgreSQL only as a SCRAM verifier
  computed client-side, so the plaintext never reaches the server.
- **Delivery to Keycloak and the reconciler.** Both read environment variables, and the
  GitOps repo forbids Secret objects. `kc-launch`, a small Go entrypoint in both images,
  reads `secret-id#field` mappings through Pod Identity and `exec`s the real process.
  Values exist only in that process's environment. The same binary works with an ECS
  task role.
- **Secrets, app session keys and the edge are retained** by `eks-lifecycle down`. The
  existing `rds-postgres` module still puts the RDS *master* password in state. That is
  pre-existing, unchanged, and noted as a follow-up.

### Realm configuration as code, applied idempotently
- **Tooling:** keycloak-config-cli `6.6.0-26.8.1` (built and tested against Keycloak
  26.8.1, same minor) runs as a Job from the reconciler image. Its image digest pins the
  configuration revision. The Flux Kustomization uses `force: true`, so a new digest
  replaces the immutable Job, and it reruns after every rebuild. `IMPORT_CACHE_ENABLED=false`
  means console drift is reverted on every run.
- **Remote state:** the reconciler deletes only resources it created.
- **Not in desired state, so never touched:** users, passkeys, group membership and
  realm signing keys. Client IDs and secrets are stable, and secrets come from Secrets
  Manager. `internal/realmcheck` enforces all of this, and requires staging to be
  identical to prod apart from hostnames and staging-only clients. A local run against
  real Keycloak 26.8.2 showed keys and client IDs unchanged across three runs.
- **The `devmoto` realm** is invite-only and passkey-only:
  - registration and password reset are disabled;
  - browser flow is an SSO cookie or a *discoverable* passkey, with no username or
    password step, so an un-enrolled user can't start enrollment from the login page;
  - WebAuthn requires a resident key and user verification;
  - a user can register a second passkey (phone and laptop) but not the same
    authenticator twice.
- **Enrollment** happens only through an invitation (execute-actions email with
  `webauthn-register-passwordless`, sent over SES from `no-reply@auth.devmoto.us`, with
  DKIM and MAIL FROM records in `devmoto.us`), or from the account console once signed
  in.
- **Recovery:** an administrator deletes the lost passkey and sends a new invitation.
- **Public registration later.** Enabling it means a reviewed change to
  `registrationAllowed` plus a registration flow that enrolls a passkey. It is not
  enabled here, and `realmcheck` would flag it.
- **App client:** `devmoto-app` is confidential, standard flow only, PKCE S256 required,
  exact redirect and post-logout URIs, no implicit flow, no password grant, no CORS
  origins. Client roles `viewer`, `sku_reserver`, `supplier_editor` and `admin` go into
  the ID token `roles` claim and are assigned through groups `devmoto-viewers`,
  `devmoto-operators` and `devmoto-admins`.
- **Administration** is separate identities in `master`:
  - password plus a **hardware security key**: cross-platform, attestation direct,
    AAGUID allow-list, PIN required;
  - groups `platform-admins` and `devmoto-user-admins` (invite and manage DevMoto users
    only);
  - `admin-cli` password grants disabled once bootstrapped.
- **Bootstrap.** The first run uses the temporary bootstrap admin
  (`KC_BOOTSTRAP_ADMIN_*`, from Secrets Manager) through a one-time overlay patch. That
  run creates the reconciler's own client-credentials identity. The patch is removed
  next, and after hardware-key admins are verified, the temporary admin is deleted and
  its secret emptied.

### Identity data lifecycle
Identity data (users, credentials and passkeys, realm keys, sessions' offline data) lives
only in PostgreSQL. The runtime, meaning namespace, pods and Jobs, holds nothing durable.

- **Remove runtime:** delete or prune the Flux Kustomization. The database, secrets,
  edge and DNS remain, and the ALB returns 503 (no healthy targets).
- **Rebuild:** re-apply. The reconciler converges configuration and everything else is
  read from the database. `eks-lifecycle down`/`up` is this case, and is verified with
  `make verify-postdeploy-persistence`.
- **Restore:** never in place on the shared instance. Restore to a *new* instance (PITR
  or snapshot), extract the `keycloak*` database with `pg_dump`, and replace only that
  database. No other workload rolls back. Exercised on staging first (`shop_keycloak
  docs/operations.md`).

### Future ECS Fargate migration
The pieces that carry identity don't depend on EKS:

- the issuer, RP ID, realm, client IDs and signing keys (in the database);
- the database and secrets (Secrets Manager, read by `kc-launch` with a task role);
- the public hostname (Terraform ALB).

Clustering (jdbc-ping) is runtime-neutral. Cutover adds an `ip` target group behind the
same listener rule, runs a migration-only start, then shifts traffic with weighted
forwarding. EKS and Fargate never run as **independent** clusters against the same
database: EKS is scaled to zero before Fargate starts, or both form one jdbc-ping
cluster over a shared network path. See `shop_keycloak docs/fargate-migration.md`.

## Consequences
- The shared cluster gains its first public entry point. It is fixed in Terraform,
  allow-listed by path, and owned outside the cluster.
- **New moving parts:** the AWS Load Balancer Controller (host-network webhooks), SES
  (sandbox until production access is granted), and a second Flux Kustomization per
  environment.
- **Staging costs more:** a second Keycloak (2 pods) and a staging app, only while the
  cluster is up. The shared ALB and WAF (about $22–26 a month if always on) are created
  and destroyed with the cluster.
- **Sign-in depends on `commerce-intel`'s availability** (see the database trade-offs).
- **The app is now public.** Its authorization is now internet-facing; `shop_product_portfolio`
  ADR 0008 covers sessions, CSRF and host pinning.

## Amendments from the rollout (2026-12-12 to 2026-12-13)
- **DNS stays in the existing zone** (above); delegated zones were rejected.
- **Ephemeral edge (2026-12-13).** The owner chose not to pay for an idle ALB. The ALB
  and WAF are now disposable, and `eks-prod` `workloads/identity/dns` writes the four
  hostname records (alias A) in the management account's `devmoto.us` zone through role
  `eks-prod-devmoto-edge-records` (landingzone, module
  `route53/scoped_record_writer_role`). Route 53's `ChangeResourceRecordSets` condition
  keys limit that role to exactly `auth.`, `app.`, `auth.staging.` and
  `app.staging.devmoto.us`, types A/AAAA, so the apex, MX/Gmail, Shopify, ACM and SES
  records stay out of reach. It is assumable only by `eks-lifecycle-platform` and the
  owner's SSO admin role in 868150784168. This reverses the earlier rejection of
  management-account access: the earlier concern was a near-admin CodeBuild role inside
  the organization's most privileged account; with these conditions its reach there is
  four hostnames, the same blast radius the ALB already had. Rejected alternatives:
  CloudFront in front (more moving parts behind a CDN) and delegated subzones.
- **WAF for encoded paths** on the edge (see Public exposure).
- **`master` realm `frontendUrl` = `http://localhost:8080`.** Applying it changes the
  master token issuer mid-import, so the first reconcile after it fails once and the Job's
  retry completes (`backoffLimit: 3`).
- **Admin security keys need the vendor's attestation roots.** The master realm requires
  `direct` attestation, which Keycloak verifies against its truststore. The image carries
  the Yubico FIDO roots and firmware 5.7+ intermediates (`shop_keycloak`
  `image/keycloak/webauthn-trust`, cross-checked between Yubico's PKI file and FIDO MDS3)
  via `KC_TRUSTSTORE_PATHS`. The AAGUID allow-list is every FIDO-certified YubiKey 5 and
  Security Key model from MDS3 (55), not a hand-picked few.
- **The staging fixture user needs a full profile** (`devmoto` requires email and names);
  it uses `pd-fixture@devmoto.invalid`.
- **SES sandbox checks the recipient's identity too,** so the least-privilege SMTP user
  (send only as `no-reply@auth.devmoto.us`) cannot email even a verified sandbox
  recipient. Invitations therefore wait for SES production access rather than widening
  the IAM policy.

## Amendment 2026-12-14: source allow-list on the edge

**Decision.** The WAF web ACL `devmoto-edge-paths` gains a rule at priority 0 that
returns 403 "Forbidden" to every source address not on an allow-list. It runs before the
encoded-path rule, the routing and the HTTP→HTTPS redirect, and covers all four
hostnames. The list is:
- the addresses in SSM parameter `/eks-prod/edge/allowed-sources` (eks-prod account),
  today the owner's home IPv4; and
- the **current** public IPs of the eks-prod NAT gateways, read at apply time. The app
  calls its issuer (`auth.devmoto.us`: discovery, token, JWKS) through the NAT, and the
  NAT is disposable, so its address changes on every `up`.

Implemented in `terraform` `edge/public_alb` v1.1.0 (`allowed_source_parameter`,
`allowed_nat_gateway_ids`) and `eks-prod` #43. The owner changes the list with
`eks-prod/scripts/edge/allowed-sources.sh set|add|remove`. The script writes the parameter
and, if the edge exists, the live IP set too, so no apply is needed.

**Why.** The owner asked whether internet-facing Keycloak can withstand AI-assisted
attackers. The design already removes the credential attacks: passkey-only sign-in,
registration off, invite-only, and the admin console and API unreachable publicly.
What remains is a vulnerability in Keycloak's pre-authentication endpoints (login,
token, discovery) or in the app. AI makes finding those cheaper, and nothing yet alerts
on Keycloak security releases. With one user today, an allow-list removes that exposure
at almost no cost, and the identity design is unchanged. Opening the edge again means
removing one input; nothing needs redesigning.

**Properties.**
- **Fails closed.** A missing parameter fails the plan. An empty list, IPv6 (the ALB is
  IPv4-only) or a prefix shorter than /8 fails a precondition, and the script refuses
  the same.
- **Addresses are kept out of Git.** They do appear in the edge unit's Terraform state,
  as every input does.
- The web ACL keeps its name, and the first apply changes it in place (plan: 1 to add,
  1 to change, 0 to destroy; the ALB, listeners and DNS are untouched).

**Consequences.**
- From any address not on the list, all four hostnames return 403. That includes the
  owner's phone on mobile data and any travel. A new home IP needs `allowed-sources.sh
  set` from home.
- GitHub-hosted runners are blocked, so `shop_keycloak`'s `postdeploy-staging` workflow
  fails by design. `make verify-postdeploy` runs from an allowed address instead.

**Before admitting a second user or relaxing the list:**
- a rate-based WAF rule;
- AWS managed rule groups (count mode first);
- an alert on Keycloak security releases;
- for users who move between networks, a private path (for example Tailscale) instead
  of a wider list.

## Amendment 2026-12-30: API clients (ADR-0022)
Accepted by the owner with the API and app plan (shop_docs#35, decisions D4 and D5).
- **`devmoto-app` doesn't change:** the browser app uses it through the server-side
  session. It keeps `serviceAccountsEnabled: false` and empty `webOrigins`.
- **A client scope `devmoto-api`:** an audience mapper (`devmoto-api`) plus the
  `devmoto-app` client-role mapper. Product Portfolio accepts bearer tokens only with
  that audience and an allow-listed `azp`.
- **One confidential client for each machine consumer** (`devmoto-api-<consumer>`):
  service-account grant only, read-only roles. None is created until a named consumer
  exists. Each secret is in Secrets Manager, with its `eks-lifecycle` retain entry in the
  same change.
- **Postdeploy checks**, run before each promotion:
  - each API client's token has `aud=devmoto-api`, only its expected roles, and a
    lifetime of 300 s;
  - a machine token can read but cannot write;
  - `devmoto-app` is unchanged.
- **Sessions don't change:** the session is 12 h from sign-in, Keycloak's SSO session is
  at most 12 h, and roles are fixed at sign-in.

- **Done:**
  - Staging (2026-12-13): `make verify-postdeploy` passed 22/22.
  - Production (2026-12-14): Keycloak live at `https://auth.devmoto.us`. The production
    admin (`terence-admin`) uses a hardware key, and the bootstrap admin is retired.
  - SES production access was granted, so invitation email works.
  - The owner was invited in realm `devmoto`, enrolled a passkey, and signed in.
  - `eks-prod-gitops` #12 published the app at `https://app.devmoto.us` with OIDC
    sign-in (image `v20261213-bf8a8abeacc1`). The owner signed in with the passkey.
  - The source allow-list (above) is merged.
- **Rollout finding:** the app's OIDC mode reuses the `session_key` field of
  `commerce-intel/product-portfolio/devmoto-operators`. That field held a value that
  wasn't valid base64; single-operator mode never read it, so nothing had noticed. The
  first OIDC pod crash-looped, while the old pod kept serving. The field was rotated
  to 32 random bytes (Secrets Manager version `623ae5c9`) and the rollout completed.
  Staging didn't catch it because it uses its own session secret.
- **Next `eks-lifecycle up`:** the edge is created with the allow-list. Check from the
  owner's address (200) and from another address (403), and that app sign-in through
  the NAT still works.
- **Deferred by the owner:** staging's physical-device check.
