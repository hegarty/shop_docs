# Plan: a JSON API and an app-style front end

**Status:** accepted by the owner on 2026-12-30, with every recommendation (D1–D12 in
section 10). The platform decision is [ADR-0022](../adr/0022-service-apis-and-browser-apps.md);
identity is the [ADR-0019 amendment of 2026-12-30](../adr/0019-keycloak-identity-provider.md).
Product Portfolio records its part in its ADR 0012 (step 1). The work follows section 8.
**Role:** API and App Front End Agent ([`agent-topology.md`](../agent-topology.md)).
**Read against:** shop_product_portfolio `main` at `70596eb`, shop_keycloak and
eks-prod-gitops `main` on 2026-12-30. File references are `repo/path:line`.

## 0. Summary
- **What it does:** it exposes what Product Portfolio does today as `/api/v1` JSON,
  described by a hand-written OpenAPI 3.1 file. A React single-page app uses the API. The
  same Go binary serves both, under `app.devmoto.us`.
- **What stays the same:** the Keycloak sign-in, the server-side session, the CSRF token,
  the route table that lists every write, and the domain stores. The HTML pages keep
  working until each one is replaced.
- **Where the risk is:** about 900 lines of view logic in `internal/web` decide what an
  operator sees. Examples: cost precedence labels, the item grouping, the review line
  defaults, and parsing of reviewer input. That logic moves into domain packages first,
  so the HTML pages and the API share one implementation (section 1).
- **Recommended location:** the front end lives in `web/` inside shop_product_portfolio,
  not in a new repository. The agent works in the same repository as the Product
  Portfolio Agent, split by path (section 5.1, section 11).
- **Four changes to today's behavior**, each for the owner to decide (section 10):
  - API writes take an `Idempotency-Key` header, including writes that have no key today;
  - resolving a review must name the review version;
  - each extraction run gets its own job id;
  - machine clients get read-only roles only.

## 1. Inventory

Every route is declared in one table, `Server.Routes()`
(`shop_product_portfolio/internal/web/server.go:105`, plus `documentRoutes`
`internal/web/documents.go:23` and `approvalRoutes` and `supplierRelationshipRoutes`
`internal/web/approval.go:25,37`). `TestRoutes_MutationSurface`
(`internal/web/surface_test.go:83`) checks the table against `AllowedOperatorWrites`
(`surface_test.go:35`).

**Legend:**
- **R**: read.
- **W**: an operator write; the workflow is in brackets.
- **S**: changes only the session.
- **Domain call**: the domain function the handler calls today.
- **Moves out of the handler**: logic that must leave `internal/web` before the API can
  share it.

### Platform and session
| Route | R/W | Domain call | Moves out of the handler |
|---|---|---|---|
| `GET /healthz`, `GET /readyz` | R | `dbx.CurrentVersion` | none |
| `GET /static/` | R | embedded files | none (the SPA gets its own asset route, section 4.2) |
| `GET /auth/login`, `GET /auth/callback`, `GET /auth/logged-out`, `POST /logout` | S | `oidcauth.Client` | none: the BFF keeps these as they are |
| `GET /auth/me` | R | session | becomes `GET /api/v1/session` (section 3.1) |
| `GET /login`, `POST /login`, `POST /logout` (operators mode, ADR 0003) | S | `auth.Authenticator` | none; not offered to the SPA |
| `GET /` | R | redirect | none |

### Catalog (projection of Shopify)
| Route | R/W | Domain call | Moves out of the handler |
|---|---|---|---|
| `GET /catalog` | R | `catalog.ListProductsFiltered`, `suppliers.List` | Cost filters are allowed only with `finance:read`, because they reveal costs (`handlers.go:48`). This becomes a permission argument to the catalog query, not a handler `if`. |
| `GET /catalog/products/{id}` | R | `catalog.GetProduct`, `costs.Latest`, `suppliers.ForItem`, `economics.UnitMargin`, `economics.SumKit` | Moves to a new `valuation` package (see below): cost precedence and labels for each variant and kit component (`pickCost` `financials.go:29`, `marginLabel` `handlers.go:88`), and the "before freight and duty" suffix (`handlers.go:104-187`). |
| `GET /inventory-items/{id}` | R | `catalog.Item`, `catalog.Inventory`, `costs.ItemHistory`, `costs.Latest`, `catalog.ItemPricing`, `catalog.PriceHistory`, `suppliers.ItemRelationships` | `itemFinancials` composition (`financials.go:56`) moves to `valuation`. |

`valuation` is a new package: the unit cost, its source and label, and the margin, for a
product, a variant or an item. The HTML handlers and the API both call it.

### Items (SKU families, ADR 0011)
| Route | R/W | Domain call | Moves out of the handler |
|---|---|---|---|
| `GET /items` | R | `catalog.ActiveVariants`, `family.Parse` | The grouping and totals (`groupItems` `items.go:158`) and the title rule (`itemTitle` `items.go:22`) are domain rules held in `web` today. They move to `family` (or a new `items` package). |
| `GET /items/{key}` | R | the same, plus `costs.Latest`, `sales.ItemSales` | Several pieces move to `items`/`valuation`: the stock value and cost range (`costItems` `items.go:219`, `costRange` `items.go:336`), and the gross margin (`marginFor` `margin.go:32`). The channel roll-ups, retired-SKU folding and the 24-month window (`itemSales` `sales.go:77`) move to `sales`. |

### SKU reservations (workflow 1)
| Route | R/W | Domain call | Moves out of the handler |
|---|---|---|---|
| `GET /skus`, `GET /skus/{id}` | R | `reservations.List`, `reservations.Get` | none |
| `GET /skus/new` | R | `skuguide` tables | Becomes `GET /api/v1/sku-guideline`, with the codes, decisions and version. |
| `POST /skus/preview` | R (computes, writes nothing) | `reservations.Preview` | `readSKUForm` (`handlers.go:261`) is form parsing; the API takes `skuguide.Input` as JSON. |
| `POST /skus` | W [reserve-sku] | `reservations.Reserve` | none |

### Suppliers (workflow 2)
| Route | R/W | Domain call | Moves out of the handler |
|---|---|---|---|
| `GET /suppliers`, `GET /suppliers/{id}` | R | `suppliers.List`, `Get`, `Items`, `Aliases`, `Relationships`; `costs.SupplierInvoices`; `catalog.ListItems` (picker) | The detail page is one read made of six calls. The API splits it into sub-resources. |
| `GET /suppliers/new` | R | none | none |
| `POST /suppliers` | W [supplier] | `suppliers.Create` | The handler matches the error text `"idempotency key"` (`handlers.go:370`). It becomes a typed error in `suppliers`. |
| `POST /suppliers/{id}/items` | W [supplier] | `suppliers.Attach` | none |
| `POST /suppliers/{id}/aliases` | W [supplier] | `suppliers.AddAlias` | none |
| `POST /suppliers/{id}/relationships` | W [supplier] | `suppliers.SetRelationship` | none |

### Documents, review and approval (workflows 3–7, ADR 0009/0010)
| Route | R/W | Domain call | Moves out of the handler |
|---|---|---|---|
| `GET /documents` | R | `documents.List(200)` | Pagination is a fixed 200 today. The store needs cursor paging. |
| `GET /documents/new` | R | `documents.DeclaredTypes`, `MaxBytes` | none |
| `POST /documents` | W [document-upload] | `documents.Upload` | none |
| `GET /documents/{id}`, `GET /documents/{id}/verify/{step}` | R | `documents.Get`, `costs.Review`, `suppliers.List`, `costs.SupplierInvoices`, `costs.Invoice`, `costs.InvoiceCosts` | **The largest move.** `reviewView` (`approval.go:114`) works out what each line shows, then `previewCost` (`approval.go:210`) adds the unit cost that approval would record. A new `costs.Review.Lines()` view model, tested in `costs`, takes both over. |
| `GET /documents/{id}/file` | R | `documents.Bytes` | none. It stays an attachment with the `sandbox` CSP (`documents.go:181`). |
| `POST /documents/{id}/retry` | W [document-upload] | `documents.Retry` | none |
| `POST /documents/{id}/reextract` | W [document-upload] | `documents.Reextract` | The model allow-list is checked in the handler (`documents.go:234-243`). It moves into `documents.Reextract`, given the configured list. |
| `POST /documents/{id}/manual` | W [document-review] | `documents.StartManual` | none |
| `POST /documents/{id}/corrections` | W [document-review] | `documents.AddEdit` | **A large move.** See (a) below. |
| `POST /documents/{id}/supplier` | W [document-resolution] | `costs.Resolve` | none |
| `POST /documents/{id}/lines` | W [document-resolution] | `costs.Review`, `costs.Resolve` | See (b) below. |
| `POST /documents/{id}/terms` | W [document-resolution] | `costs.Resolve` | none |
| `POST /documents/{id}/approve`, `/reject` | W [invoice-approval] | `costs.Approve`, `costs.Reject` | The blocking count in `resolveErr` (`approval.go:334`) moves to `BlockedError`. |
| `POST /cost-records/{id}/correct` | W [cost-correction] | `costs.Correct` | Item-reference and conversion parsing (`approval.go:504-545`) moves to `costs`. |

**What `reviewView` decides today:** the SKU and where it came from (printed,
preselected, approved mapping, catalog), whether a line is pending, the conflicts, the
default conversion (it repeats `load`'s default at `costs/review.go:396`), and where each
field's value came from (printed, corrected, tidied, catalog).

**(a) Corrections:** the handler decodes the draft, applies earlier edits, parses the
field path, reads the old value and checks the new value against the schema
(`documents.go:274-346`). This becomes `documents.Correct(ctx, CorrectRequest)`.

**(b) Line resolution:** two pieces of logic move:
- `lookupItem` (`approval.go:446`) turns a SKU or `id:` reference into an item; it moves
  into `matching`/`costs`;
- the handler finds edits by comparing each posted field with its `shown_` copy. The API
  sends explicit edits instead.

### Workers (not HTTP, unchanged)
- **`cmd/extract`:** claims `document_jobs`, calls Bedrock and writes extractions.
- **`cmd/sync`:** a CronJob that writes the catalog projection.

Neither is reachable over HTTP, and the API does not change that.

### shop_ingestor
| Route | R/W | Notes |
|---|---|---|
| `POST /webhooks/orders/create`, `POST /webhooks/orders/updated` (`shop_ingestor/cmd/ingestor/main.go:138`) | W (Shopify→ingestor, HMAC) | Not deployed. It is a webhook receiver, not an operator API. Out of scope. |
| `GET /healthz` | R | none |

Operators reach the ingestor's data only through Product Portfolio (`internal/sales`,
read-only transaction). See section 4.4.

### What the inventory shows
- **Writes:** the 16 operator writes in `AllowedOperatorWrites` are the only writes.
- **Idempotency keys:** only 4 of them take one today: `POST /skus`, `POST /suppliers`,
  `POST /documents` and `/approve`.
- **Concurrency:**
  - approval checks the review version (`costs/store.go:468`);
  - resolution checks only the extraction id (`costs/store.go:246`). Two reviewers saving
    lines at the same time both succeed, and the last write wins for each line.

## 2. API contract

### 2.1 Shape
- **Paths:** `/api/v1/...`. Only a breaking change adds `/api/v2`, and v1 then stays up
  until its last client moves. Additive changes (a new field or endpoint) stay in v1. The
  spec carries `info.version` as semver.
- **Spec-first:** `api/openapi.yaml` in shop_product_portfolio is hand-written and is the
  source of truth.
  - Go server interfaces and types are generated with `oapi-codegen` (strict-server mode).
    A handler missing for an operation fails to compile.
  - The TypeScript client is generated with `openapi-typescript` plus `openapi-fetch`.
  - Both generated outputs are committed. CI regenerates them and fails on any diff.
- **IDs:** numbers for this service's own rows. Shopify IDs travel as the numeric tail
  that is already used in URLs (`toGID`); the API never exposes `gid://` strings.
- **Money and quantities:** JSON strings holding exact decimals (`"12.3400"`). Never JSON
  numbers.
  - The schema type is `Decimal`: `type: string`, with
    `pattern: ^-?\d+(\.\d+)?$`. Money is `{amount: Decimal, currency: ISO-4217}`. The
    stored scale is kept, as `costs.Stored` produces it.
  - A lint test rejects `type: number` anywhere in the spec. Counts use `integer`.
- **Times:** RFC 3339 UTC. Dates are `YYYY-MM-DD`.

### 2.2 Resources (v1)
| Domain | Resources | Notes |
|---|---|---|
| Session | `GET /session` | operator, roles, permissions, `expiresAt`, `csrfToken` (section 3.1) |
| Catalog | `GET /products`, `GET /products/{id}`, `GET /inventory-items/{id}`, `GET /inventory-items/{id}/history`, `GET /sync-status` | Cost fields are present only with `finance:read`. They are left out of the response, never returned as null. |
| Items | `GET /items`, `GET /items/{key}`, `GET /items/{key}/sales` | Sales are a separate request, so the page draws stock first. |
| SKU guideline | `GET /sku-guideline` | codes, decisions, version, doc URL |
| Reservations | `GET /sku-reservations`, `GET /sku-reservations/{id}`, `POST /sku-reservations:preview` (R), `POST /sku-reservations` (W) | `:preview` is a read, like `POST /skus/preview` today |
| Suppliers | `GET /suppliers`, `GET /suppliers/{id}`, `GET /suppliers/{id}/items`, `.../aliases`, `.../relationships`, `.../invoices`; `POST /suppliers`, `POST /suppliers/{id}/items`, `.../aliases`, `.../relationships` | |
| Documents | `GET /documents`, `GET /documents/{id}`, `GET /documents/{id}/file`; `POST /documents` (multipart) | |
| Jobs | `GET /documents/{id}/jobs`, `GET /jobs/{jobId}`; `POST /documents/{id}/jobs` with `{kind: "retry" \| "reextract", model?}` (W) | section 2.5 |
| Review | `GET /documents/{id}/review` (ETag = review version); `POST /documents/{id}/review/manual`, `.../corrections`, `.../supplier`, `.../terms` (W); `PUT /documents/{id}/review/lines/{index}` (W) | The response to every review write is the recalculated review: checks, lines, version. |
| Approval | `POST /documents/{id}/approval`, `POST /documents/{id}/rejection` (W) | |
| Costs | `GET /cost-records?item=`, `GET /invoices/{id}`, `POST /cost-records/{id}/corrections` (W) | |
| Models | `GET /extraction-models` | from `EXTRACTION_MODELS`, default first |

- **Each API write is an existing workflow over a new transport.** The `PUT` of one line
  calls `costs.Resolve` with one entry in `Lines`, so it changes nothing about what can
  be written. The workflow and permission of each route are those in
  `AllowedOperatorWrites` and `writePerms` (`surface_test.go:35-63`).
- **Not in v1:** triggering a catalog sync. That would be a new write, and it needs an
  ADR (section 10, decision D6).

### 2.3 Lists
- **Pagination:** cursors (`?limit=50&cursor=<opaque>`), returning
  `{items, nextCursor}`. `limit` is at most 200.
  - The catalog list uses page and offset today (`catalog.ListProductsFiltered`). The
    cursor wraps the sort key and id; the store learns keyset paging in the domain PR.
- **Filters:** only those the domain supports today, under the same permission rules:
  - `products`: `cost=missing`, `supplier=` (both need `finance:read`);
  - `documents`: `status=`;
  - `items`: `q=`.
- **Sorting:** `sort=` from a short list for each resource. An unknown value is a 400,
  not ignored.

### 2.4 Errors
- **Format:** every error is `application/problem+json` (RFC 9457), with
  `type`, `title`, `status`, `detail` and `instance`, plus:
  - `code`: stable, for example `stale_review`, `blocked`, `idempotency_mismatch`,
    `not_reextractable`, `model_not_allowed`;
  - `errors[]`: `{pointer, message}` for field validation;
  - `checks[]`: for `blocked`, the blocking checks.
- **Codes:**

| Status | Meaning |
|---|---|
| 400 | malformed request |
| 401 | no session or token |
| 403 | role, CSRF or origin |
| 404 | not found |
| 409 | state conflict: already approved, rejected, not re-extractable |
| 412 | If-Match mismatch |
| 413 | upload too large |
| 415 | unsupported media type |
| 422 | domain validation or a blocked approval |
| 428 | If-Match or Idempotency-Key missing |
| 429 | rate limited |

- **Domain errors map one to one:** each typed error the stores already return
  (`documents.Err*`, `costs.Err*`, `reservations.Conflict`, `suppliers.Err*`) maps to one
  problem `code`, in one table in `internal/api`.

### 2.5 Writes: idempotency, concurrency, jobs
- **Idempotency-Key:** required on every API `POST`; 428 without it.
  - Where the domain already takes a key (reserve, supplier create, upload, approve), it
    is passed through.
  - For the other writes, a new table `api_idempotency` stores
    `(tenant, actor, key) → (route, request hash, status, response body)` for 24 h. A
    repeat returns the stored response. The same key with a different body is a 422
    `idempotency_mismatch`.
  - The table is written in the workflow's own transaction, so it is added to every
    workflow's allowed tables in the surface test. This is decision D1.
- **Optimistic concurrency on the review:**
  - `GET /documents/{id}/review` returns `ETag: "x<extraction>.e<edit>.r<resolution>"`,
    the existing `Review.Version` (`costs/review.go:315`);
  - every review write and the approval require `If-Match` (428 if missing, 412 if
    stale);
  - approval keeps sending `version` in the body as well, so the audit records the
    version the approver saw (`costs/store.go:676`);
  - `costs.Resolve` gains an optional expected version. The HTML forms keep today's
    extraction-only check until those pages retire. This is decision D2.
- **Other resources:** suppliers and reservations have no version today. Their writes are
  creates and appends, so they need no If-Match.
- **Jobs:**
  - **Today:** `document_jobs` holds one row per document, reused by retry and re-extract
    (`documents/store.go:245,293`).
  - **Migration (expand-only):** a `run` counter on `document_jobs`, plus a
    `document_job_runs` history table that the worker writes on claim, success and
    failure. The job id is `{documentId}.{run}`. This is decision D3.
  - **A job resource:**
    `{id, kind: extraction, status: queued|running|succeeded|failed, model, attempts, maxAttempts, errorCode, createdAt, updatedAt, progress?: {step, of}, extractionId?}`.
  - **Progress:** the worker makes one Bedrock call per section group (matrix row H8), so
    "section k of n" is real progress, written when each call returns.
  - **Starting a job:** returns `202` with `Location: /api/v1/jobs/{id}`.
- **Uploads:** `POST /documents` (multipart, the same 15 MB limit, `documents.MaxBytes`) returns
  `201` with the document and its first job. A duplicate upload (same SHA) returns `200`
  with `duplicate: true`, as the HTML page's `?duplicate=1` does today.

### 2.6 How the spec is checked against the server
CI and `make verify` run four checks:
1. **Generation is current:** regenerating the Go and TS code from `openapi.yaml` gives no
   diff.
2. **Spec matches the route table:** `TestAPI_SpecMatchesRoutes`. Every operation in the
   spec is a `Route` in `Routes()`, and every `/api/v1` route is in the spec, with the
   same method, path, permission and workflow.
   - The permission and workflow are recorded in the spec as `x-permission` and
     `x-workflow`.
3. **Responses match the spec:** the test harness wraps the API in a `kin-openapi`
   validator. Any response that doesn't match the spec fails the test that produced it.
4. **Spec lint:** no `type: number`; every write has `x-workflow`; every operation has
   `x-permission`.

## 3. Auth

### 3.1 Browser: same-origin BFF
- **No change to sign-in:** `/auth/login` and `/auth/callback` keep the Authorization
  Code + PKCE flow and server-side sessions (`oidcauth/oidcauth.go:1-23`, ADR 0008). The
  browser never sees a token.
- **Cookie:** `__Host-pp_session`, `Secure`, `HttpOnly`, `Path=/`, host-only (no
  `Domain`), as today.
  - It stays `SameSite=Lax` (`oidcauth.go:390`). Lax is needed for the cross-site return
    from Keycloak.
  - Against cross-site writes, the API relies on the CSRF header plus the Origin check,
    as the forms do today.
- **CSRF:** the per-session token already exists (`ValidCSRF`, `server.go:236`).
  - `GET /api/v1/session` returns it.
  - Every API write sends it as `X-CSRF-Token`; a missing or wrong token is a 403
    problem.
  - The existing `sameOrigin` check (`server.go:266`) also applies. A
    `Sec-Fetch-Site` that is present and not `same-origin` is refused.
- **No CORS:** no `Access-Control-*` headers, ever. `webOrigins: []` stays empty on
  `devmoto-app`.
- **Expiry:**
  - **Today:** the session lasts 12 h, measured from sign-in (`oidcauth.go:123`). Roles
    are fixed when the operator signs in.
  - **Keycloak:** the SSO session is 8 h idle and 12 h at most
    (`shop_keycloak/config/realms/prod/10-devmoto.yaml:37-38`).
  - **In the SPA:**
    - it reads `expiresAt` from `/session`;
    - 5 minutes before expiry it shows a non-blocking banner, "Your session ends at
      14:05. Sign in again to keep working";
    - on any 401 it keeps unsaved form state in `sessionStorage` (never anything secret),
      sends the browser to `/auth/login?next=<current route>`, and restores the state on
      return. While the Keycloak SSO session is still alive, the sign-in is silent.
  - **No change in v1:** no sliding expiry and no in-session refresh of roles. A role
    change takes effect at the next sign-in, as today. This is decision D5.
- **Host check:** `allowedHost` (`server.go:246`) stays. The API answers only to
  `app.devmoto.us` and `app.staging.devmoto.us`.

### 3.2 Machine clients: bearer tokens
- **Token:** Keycloak client credentials. The client sends
  `Authorization: Bearer <access token>` to the same `/api/v1`.
- **Validation:** the server checks the JWT signature against the issuer's JWKS (the same
  `coreos/go-oidc` verifier), plus `iss`, `exp`, `aud` containing `devmoto-api`, and
  `azp` in a configured allow-list.
  - Roles come from the `roles` claim. They are filtered against `auth.Roles`, as the
    session roles are.
- **Actor:** the audit actor is `client:<azp>`.
- **No CSRF on bearer requests.** A request that carries both a session cookie and a
  bearer token is refused (400), so a browser cannot be made to send both.
- **Read-only in v1:** machine clients get read-only roles (`viewer`, `finance_viewer`).
  A machine write is a new kind of actor and needs an ADR (decision D4).
- **Reach:** the edge WAF allows only the owner's address and the NAT gateways
  (`eks-prod/us-east-1/workloads/identity/edge/terragrunt.hcl:46-50`). An external machine
  client cannot reach the API until the owner widens that list.
  - In-cluster clients (for example `shop_analytics`) call the Service directly. That
    needs a CiliumNetworkPolicy ingress rule and the Service name in `AllowedHosts`.

### 3.3 Endpoint-to-role mapping
| Permission | Roles (`internal/auth/auth.go:52`) | API |
|---|---|---|
| `catalog:read` | every role | session, products, inventory items (without costs), items (units, no net sales), sync status, guideline, reservations (read), suppliers (read), extraction models |
| `finance:read` | finance_viewer, cost_reviewer, cost_approver, admin | cost fields and cost filters; item net sales and margin; documents, files, jobs, review (read); invoices; cost records |
| `sku:reserve` | sku_reserver, admin | `POST /sku-reservations`, `:preview` |
| `supplier:write` | supplier_editor, cost_approver, admin | supplier create, items, aliases, relationships |
| `document:upload` | cost_reviewer, cost_approver, admin | `POST /documents`, `POST /documents/{id}/jobs` |
| `cost:review` | cost_reviewer, cost_approver, admin | review manual, corrections, supplier, lines, terms |
| `cost:approve` | cost_approver, admin | approval, rejection, cost-record corrections |

The spec records each operation's permission as `x-permission`, and the route table
enforces it.

### 3.4 What shop_keycloak adds
These are the Identity Agent's changes, made through a PR in shop_keycloak:
- **A client scope `devmoto-api`** with an audience mapper (`included.custom.audience:
  devmoto-api`) and the `devmoto-app` client-role mapper. Machine tokens then carry
  `aud=devmoto-api` and `roles`.
- **One confidential client for each machine consumer**, named
  `devmoto-api-<consumer>`.
  - Settings: `serviceAccountsEnabled: true`, `standardFlowEnabled: false`,
    `directAccessGrantsEnabled: false`, default scope `devmoto-api`.
  - Its service account gets only read roles.
  - Its secret lives in Secrets Manager, with its `eks-lifecycle` retain entry in the
    same change. Nothing is made until a consumer exists (decision D4).
- **No change to `devmoto-app`.** The SPA uses the existing confidential client through
  the BFF.
- **Postdeploy checks** (`shop_keycloak/tests/postdeploy`), added to the suite run before
  each promotion:
  1. a client-credentials token for each API client has `aud=devmoto-api`, has only the
     expected roles, and lasts 300 s;
  2. `devmoto-app` still has `serviceAccountsEnabled: false` and empty `webOrigins`;
  3. `GET https://app.../api/v1/session` with that token is refused (session-only), and
     `GET /api/v1/products` with it returns 200;
  4. a write with that token returns 403.

## 4. Server architecture

### 4.1 One binary, one route table
- **No web framework:** the API uses the standard `net/http` router, which has matched
  on method and path parameters since Go 1.22 and already routes every page
  (`internal/web/server.go:163`). `oapi-codegen` generates the server code for
  `net/http` (`std-http`), so there is still one router and one middleware chain. Gin,
  Echo and similar frameworks would mean rebuilding the route-table enforcement on a
  second router, and their JSON binding works against decimal-string money. This is
  decision D12.
- **Layout:** `internal/api` holds the generated strict-server interface and thin
  handlers:
  - decode the JSON;
  - call the domain;
  - map errors to problems;
  - encode the response.
- **Shared code:** `internal/web` (HTML) and `internal/api` call the same domain packages.
  After section 1's moves, neither holds business rules.
- **One route table:** API routes are added to `Server.Routes()` as `Route` values (with
  `API: true`), so the existing middleware keeps applying:
  - host check;
  - authentication: session or bearer;
  - permission;
  - body limit;
  - CSRF, from the header for API routes.

  `TestRoutes_MutationSurface` then sees them.
- **What differs for API routes:**
  - JSON and problem responses instead of redirects;
  - a 401 instead of a redirect to sign-in;
  - CSRF read from the header instead of the form field.
- **One mux:** `/api/v1/` is mounted beside the HTML routes. The SPA is served under
  `/app/` during the migration (section 4.2).

### 4.2 Serving the SPA under the existing CSP
- **The CSP stays as it is:** `default-src 'self'; frame-ancestors 'none'; form-action
  …; base-uri 'none'` (`server.go:174`). Nothing in the plan needs `unsafe-inline`.
  - Vite's production build emits only external `<script type="module" src>` and
    `<link rel="stylesheet">`.
  - Turn off the module-preload polyfill (`build.modulePreload.polyfill = false`), which
    would otherwise inject an inline script.
  - **No CSS-in-JS that injects `<style>` tags**: CSS Modules or plain CSS files only.
  - React's `style={...}` sets properties through the CSSOM, which the CSP allows. Even
    so, lint against it except for computed widths (progress bars use `<progress>`).
  - `index.html` carries no inline anything. The CSP check in the acceptance suite
    loads every SPA route and fails on any CSP violation report.
- **Paths:**
  - assets at `/app/assets/<name>-<hash>.js|css`;
  - every other `/app/*` path returns `index.html`, for client-side routing.
- **Cache headers:**
  - **hashed assets:** `Cache-Control: public, max-age=31536000, immutable`;
  - **`index.html`:** `no-store`, as every page is today;
  - the global `no-store` in `securityHeaders` is overridden only on `/app/assets/`.
- **Versioning:** the build writes `web/dist/version.json` with the image version. The
  SPA compares it with `X-App-Version`, which every API response carries. On a mismatch
  it offers "A new version is available — reload", and never reloads without asking.
- **Embedding:** `//go:embed all:dist` in a small `internal/spa` package.
  - A committed stub `internal/spa/dist/index.html` keeps `go build` and `go test`
    working without Node.
  - The Docker build replaces the stub with the real build.

### 4.3 Docker build
```
FROM node:24-bookworm-slim AS web      # pinned by digest
WORKDIR /web
COPY web/package.json web/package-lock.json ./
RUN npm ci --ignore-scripts
COPY web/ ./
RUN npm run build                       # tsc --noEmit && vite build → /web/dist

FROM golang:1.26.12-bookworm AS build   # as today
…
COPY --from=web /web/dist ./internal/spa/dist
RUN for b in portfolio sync migrate extract; do … ; done
```
- **The final stage doesn't change:** distroless, nonroot, numeric `USER`
  (`TestDockerfile_NumericUser`).
- **`scripts/container-smoke.sh` gains two checks:**
  - `GET /app/` returns 200 with the CSP;
  - a hashed asset returns 200 with `immutable`.

### 4.4 The ingestor's data
- **No ingestor API in this plan.** Product Portfolio already reads the ingestor's tables
  read-only (`internal/sales`, in a `READ ONLY` transaction), and the operator app is its
  only consumer.
  - A second API would mean a second auth integration, a second ingress and a second
    contract, with no consumer.
- **Revisit when** something other than the operator app needs order data (for example
  `shop_analytics` over HTTP rather than SQL). Then the ingestor gets its own `/api/v1`
  under the same platform ADR (section 9.2).

## 5. Front end

### 5.1 Stack and where it lives
| Choice | Recommendation | Reason |
|---|---|---|
| Language and build | TypeScript (strict), Vite (current major, pinned) | as chosen by the owner |
| UI library | React 19 | as chosen by the owner |
| Server state | TanStack Query v5 | as chosen; caching, background refresh, optimistic updates, polling |
| Router | **TanStack Router** (not React Router) | Typed search parameters (filters, cursors) checked against a schema; it fits TanStack Query's loaders. |
| API client | `openapi-fetch` + `openapi-typescript` | Types come from the spec; the runtime adds only a small fetch wrapper. |
| Components | **React Aria Components** + CSS Modules | Accessible behavior without imposed styles; no runtime `<style>` injection, so it fits the CSP. |
| Forms | small custom hooks over native form elements | The server decides validity. Client checks are format only (decimal, required). |
| Upload | `XMLHttpRequest` for upload progress | `fetch` has no upload progress events. |
| Location | **`web/` in shop_product_portfolio** | One PR can change the domain, the API, the spec and the screen. The SPA ships in the same image, and the go-rod suite can drive it. A separate repository would need cross-repo version pinning for no gain while there is one service. |

### 5.2 Structure
```
web/
  package.json, package-lock.json, tsconfig.json, vite.config.ts, eslint.config.js
  src/
    api/          generated schema.d.ts (committed), client.ts (CSRF header, Idempotency-Key, problem parsing, 401 handling)
    app/          router, query client, session provider, layout, error boundary
    features/
      documents/  list, upload, review (supplier · lines · terms · checks · approve), jobs
      items/  catalog/  suppliers/  skus/
    ui/           design tokens (CSS custom properties), primitives over React Aria
    test/         MSW handlers generated from the spec examples
```

### 5.3 State and caching rules
- **Query keys** follow resources: `['document', id]`, `['review', id]`,
  `['job', jobId]`, `['items', params]`.
- **Freshness:**
  - **lists:** `staleTime` 30 s, refreshed when the window regains focus;
  - **the review:** `staleTime` 0, and it is the ETag source for writes;
  - **finance data:** never cached across a sign-out. A sign-out clears the query cache.
- **Optimistic updates, only where the server cannot disagree for a reason the reviewer
  would miss:**
  - choosing a line's disposition, which shows as pending;
  - adding an alias;
  - attaching items to a supplier.

  Each is reconciled with the server response, which is the recalculated review. **Never
  optimistic:** approval, rejection, cost corrections, the blocking count, SKU
  reservation.
- **Writes are queued in order for each document**, so each review write sends the ETag
  returned by the previous one. A 412 refetches the review and asks the reviewer to look
  again at the changed line.
- **Errors:** problem responses map to inline field errors (`errors[].pointer`), toasts
  for conflicts, and a page-level error for 5xx with the request id. A 403 says which
  role is missing.

### 5.4 Accessibility baseline
- **Target:** WCAG 2.2 AA.
- **Keyboard:** every action works from the keyboard. The review's line table has row
  navigation (arrow keys) and a shortcut to the next unresolved line.
- **Announcements:** focus is managed on route change and after save. Live regions
  announce saves, job progress and the change in the blocking count.
- **No color-only signals:** each check shows its severity as an icon plus text.
- **Automated checks:** `axe-core` runs in component tests and in the browser suite, on
  every screen.

### 5.5 Visual design
- Start from the current `app.css` tokens: color, spacing, type. Define them as CSS
  custom properties in `ui/tokens.css`.
- Build a short design-reference page at `/app/_design` (dev builds only) showing each
  primitive in each state.
- The owner reviews it in staging before the first screen ships. Beyond tokens and
  primitives, no visual decisions are made without the owner (decision D8).

### 5.6 Screens, in order, and what "app-like" means for each
1. **Invoice review**, first and in detail:
   - **Upload:**
     - drag-and-drop, or a picker, onto the documents list;
     - type and size are checked before sending;
     - a per-file progress bar (XHR);
     - when the upload finishes, a row appears with its job status, without a page load.
   - **Extraction status:** the row and the document header poll
     `GET /jobs/{id}`, every 2 s while queued or running and every 10 s after a minute.
     Polling stops on success or failure. Progress shows "section k of n", and errors
     show the error code's text with Retry.
   - **Re-extract:** a model picker from `GET /extraction-models`. Starting it returns a
     job, and the review shows "re-extracting with <model>" plus progress. When the job
     succeeds, the review reloads to the new extraction, with a note that line decisions
     were not carried over (ADR 0009 amendment).
   - **Lines resolving in place:**
     - each line is a row: printed values with their source, the SKU (with item search
       from `GET /items?q=`), the disposition, the conversion and the preview unit cost;
     - changing a field sends `PUT /review/lines/{i}` with If-Match, after a short pause
       or when the field loses focus;
     - the row shows saving, saved or error states;
     - the server's recalculated review replaces the lines and checks.
   - **Live check count:** the checks panel and the blocking count in the header redraw
     from each write's response. "3 to address" becomes "2 to address" as the reviewer
     works, with a live-region announcement. The SPA never computes the count itself.
   - **Supplier and terms:** inline forms with field errors from the problem response.
   - **Approval:**
     - the button is enabled only when the server's review says nothing blocks;
     - a confirmation shows the review version, the totals and the cost records approval
       will write, all from the review response;
     - the approval is sent with If-Match and an Idempotency-Key that is fixed when the
       dialog opens;
     - a `blocked` or `stale_review` response reopens the checks, and a success shows
       the invoice and its cost records.
   - **The original document** stays a download, under the sandbox CSP. An inline
     preview beside the lines is decision D7.
2. **Documents list:** filter by status, with cursor paging and in-place status updates
   for running jobs.
3. **Items and item page:** search as you type; stock first, then sales and margin loaded
   separately.
4. **Catalog and product, and inventory item.**
5. **Suppliers:** create inline; attach items with a searchable multi-select; aliases and
   relationships inline.
6. **SKU reservation:** the preview updates as the reviewer types (debounced
   `:preview`), with the guideline issues shown next to the fields. Reserve, then copy.

## 6. Testing
| Layer | What | Where |
|---|---|---|
| Domain | the logic moved out of `web` (section 1), with tests that move with it or are added | `internal/costs`, `valuation`, `items`, `sales`, `documents` |
| Contract | `TestAPI_SpecMatchesRoutes`; response validation against the spec in every API test; spec lint (no `number`, `x-workflow` on writes) | `internal/api` |
| Write surface | `TestRoutes_MutationSurface` extended (see below) | `internal/web/surface_test.go` |
| Reads don't write | `TestRoutes_ReadsDoNotWriteAndWritesStayInTheirTables` extended to every API route and workflow (table diffs) | the same |
| Authorization | one row per role and endpoint: 403 or 2xx; CSRF missing or wrong; cross-origin; bearer on a write gives 403; cookie and bearer together give 400 | `internal/api` |
| Concurrency and idempotency | stale If-Match gives 412; replay returns the same body; same key with another body gives 422; concurrent approvals give exactly one invoice | `internal/api` |
| Front-end unit | Vitest + Testing Library + MSW (handlers from the spec examples); axe | `web/src/**` |
| End to end | **keep go-rod**: the existing `acceptance/` harness (embedded Postgres, Shopify fake, scripted model, fixed clock) drives the SPA exactly as it drives the HTML pages | `acceptance/` |

**How the write-surface test is extended:** a new
`AllowedAPIWrites map[string]string`, for example
`"POST /api/v1/documents/{id}/approval": "invoice-approval"`. Every API route that writes
must be in it, and every workflow it names must be a workflow of
`AllowedOperatorWrites`, with the same permission. So **no API write can exist outside
the enumerated workflows**: adding one fails the test unless the allow-list changes, and
that change needs an ADR.

- **Why go-rod rather than Playwright:**
  - go-rod keeps `make verify` as one Go command that sets up its own dependencies;
  - it reuses `internal/harness` and per-role logins;
  - `TestAcceptanceMatrix_ReferencesRealTests` keeps working, because the tests stay
    Go tests.

  Playwright would add a second test runner, a Node-driven server start, and matrix
  references to tests outside Go. **Revisit** only if go-rod cannot drive something the
  SPA needs (for example file drag-and-drop; go-rod can set input files, and drag-drop
  is tested at the component level).
- **The acceptance matrix:** each SPA screen adds rows, or extends the existing rows (I1,
  I2, I13, I20, I21…) with the SPA test names. A retired HTML page's browser tests are
  replaced, never deleted without a replacement, in the same PR that retires the page.
- **`make verify`:** adds `web-verify`, which runs `npm ci --offline` from a committed
  lockfile, then `tsc`, `eslint`, `vitest` and `vite build`. Node is pinned in
  `web/.nvmrc`, and the CI job installs it.
  - The Go-only target stays available, as `make verify-go`.

## 7. Security and operations
- **Rate limiting:**
  - **in process:** a token bucket per actor (session subject or client `azp`) and route
    class: reads 20/s with a burst of 60; writes 5/s; uploads 1/s. Over the limit is a
    429 problem with `Retry-After`;
  - **one replica** (`eks-prod-gitops/apps/commerce-intel/shop-product-portfolio/deployment.yaml:10`),
    so an in-memory limiter is accurate. It must move to a shared store before a second
    replica;
  - **at the edge:** an ALB WAF rate-based rule is optional, because the source
    allow-list already limits who can reach the edge.
- **Audit:**
  - every write is already audited in the domain transaction. Each API write adds
    `via: "api"`, the request id and, for bearer clients, `client: <azp>` to the audit
    detail;
  - reads are not audited as events. They appear in the access log.
- **Access log:** one structured line for each API request, with:
  - the route pattern (never the raw path with IDs), method and status;
  - duration, actor, request id and the response size.

  It never contains bodies, query values for finance filters, tokens or cookies.
- **Metrics:** OTel HTTP server metrics, labeled by route pattern and status, through the
  existing exporter (`cmd/portfolio/main.go:49`); and a job queue-age gauge from
  `document_jobs`.
- **Ingress and hosts:** no change for the SPA.
  - The ALB already routes `app.devmoto.us/*` and `app.staging.devmoto.us/*` to the web
    pod (`edge/terragrunt.hcl:70-87`), through the TargetGroupBinding in
    `components/portfolio-oidc`.
  - The web pod's CiliumNetworkPolicy allows ingress on 8080 and egress to
    `auth.devmoto.us`, which the bearer JWKS check needs
    (`components/portfolio-oidc/networkpolicy.yaml`).
  - An in-cluster machine client needs a new ingress rule from its namespace, prepared
    as an eks-prod-gitops PR, only once one exists.
- **CSP:** unchanged (section 4.2). `connect-src` follows `default-src 'self'`, which
  covers fetch and SSE.
- **SSE, if adopted later:**
  - the ALB idle timeout (60 s by default) needs a heartbeat every 20 s;
  - `WriteTimeout: 60s` (`cmd/portfolio/main.go:122`) would end every stream, so the
    stream handler needs `http.ResponseController` to clear its write deadline;
  - one stream per tab, through the same session and host checks.

  Polling at 2 s for a job that takes a minute or less costs about 30 requests. SSE is
  worth it only if review becomes collaborative (two reviewers at once).

## 8. Sequencing

Each step is one PR in shop_product_portfolio unless noted. `make verify` passes after
each, and each is recorded in SESSION.md. The **Owner** column marks the steps that need
an owner decision first.

| # | PR | Scope | Tests | ADR | Rollout and rollback | Owner |
|---|---|---|---|---|---|---|
| 0 | shop_docs: this plan, and the agent map | docs | trufflehog | none | merge | **approve plan** |
| 1 | ADR 0012: API and SPA (proposed) | ADR, matrix rows reserved | docs_test | 0012 | none | **accept ADR, D1–D12** |
| 2 | domain: `costs.Review.Lines()`, `documents.Correct`, reference lookup in `matching`, model allow-list in `documents` | moves code; no behavior change | existing browser tests unchanged; new unit tests | none | normal promotion; revert the image | |
| 3 | domain: `valuation` and `items` packages; `sales` roll-ups; typed supplier errors | moves code | the same | none | the same | |
| 4 | domain: keyset paging for products and documents | store | unit and integration | none | the same | |
| 5 | API skeleton: `api/openapi.yaml`, code generation, `internal/api`, problems, `GET /session`, spec-matches-routes, spec lint, response validation, `AllowedAPIWrites` (empty) | read only | contract | 0012 | the same; the API is behind `API_ENABLED` (off in production until PR 7) | |
| 6 | read-only API: products, inventory items, items, sales, guideline, reservations, suppliers, sync status | reads | contract, auth matrix, reads-don't-write | 0012 | staging with `API_ENABLED=on`; production after verification | |
| 7 | SPA shell: `web/`, Docker web stage, `internal/spa`, `/app/` with sign-in and session-expiry handling, the design-reference page, CSP check, version banner | front end | Vitest, go-rod sign-in, CSP, axe | 0012 | `/app/` on in staging; production after the owner checks the design | **design tokens (D8)** |
| 8 | migration: `api_idempotency`; `document_jobs.run` + `document_job_runs`; worker progress | schema (expand-only) | migration and worker tests | 0012, 0009 amendment | the old image runs on the new schema (ADR 0007) | **D1, D3** |
| 9 | document API: list, detail, file, upload, jobs, re-extract | writes [document-upload] | contract, idempotency, surface | 0012 | `API_ENABLED` | |
| 10 | review API: review GET with ETag; manual, corrections, supplier, line PUT, terms; `Resolve` expected version | writes [document-review, document-resolution] | 412 and 428, concurrency, surface | 0012, 0010 amendment | the same | **D2** |
| 11 | approval API: approval, rejection, cost-record corrections | writes [invoice-approval, cost-correction] | exactly one invoice under concurrency; blocked gives 422 with checks | 0012 | the same | |
| 12 | SPA: documents list and upload with progress; job polling | front end | go-rod upload→extract→status; Vitest | none | `/app/documents` in staging; links from the HTML list | |
| 13 | SPA: invoice review end to end (section 5.6.1) | front end | go-rod: resolve, check count, re-extract, approve (rows I1, I2, I20, I21 extended) | none | staging. **The owner reviews one real document in staging, then production.** | **go / no-go** |
| 14 | retire the HTML review: `/documents/*` HTML redirects (308) to `/app/documents/*`; the HTML handlers and templates are removed | removes code | browser tests now on the SPA; the surface test drops those HTML writes from `AllowedOperatorWrites` and keeps the API ones | 0012 amendment | revert the PR to bring the pages back | **retire** |
| 15–18 | SPA and API for suppliers, SKU reservation, items and item page, catalog; each retires its HTML pages in a following PR | the same pattern | the same | none | the same | **each retirement** |
| 19 | move the SPA to `/` (old paths redirect); `/static/` removed | routing | the same | 0012 amendment | revert | **yes** |
| K | shop_keycloak: the `devmoto-api` scope and its postdeploy checks; machine clients only when a consumer exists | identity | postdeploy (section 3.4) | ADR-0019 amendment | the Identity Agent's normal promotion | **D4** |
| G | eks-prod-gitops: `API_ENABLED` per environment; later, CNP ingress for an in-cluster client | manifests | `validate.sh` | none | human merge; revert | **each promotion** |

- **Order:** steps 2–4 can land before the ADR is accepted, since they only move code.
  Each later step depends on the one before it. PRs K and G follow the steps that need
  them.
- **Durable units:** no new AWS durable unit appears before PR K adds machine-client
  secrets. Each of those gets its `eks-lifecycle` retain entry in the same change.

## 9. ADRs to write

### 9.1 shop_product_portfolio ADR 0012: JSON API and app front end (draft)
> Product Portfolio exposes its operator workflows and reads as a versioned JSON API under
> `/api/v1`, described by a hand-written OpenAPI 3.1 document that is the source of truth;
> Go server types and the TypeScript client are generated from it and CI fails when either
> drifts or when any route and the spec disagree. The API is served by the same binary,
> through the same route table, middleware and domain packages as the HTML pages, so every
> API write is one of the workflows in `AllowedOperatorWrites` with the same permission,
> audit and transaction; a second allow-list, `AllowedAPIWrites`, maps each API write to
> its workflow and cannot name a new one without an ADR. Browsers use a same-origin BFF:
> the existing OIDC sign-in and HttpOnly session cookie, an `X-CSRF-Token` header on
> writes, no CORS. Machine clients use Keycloak client-credentials tokens with audience
> `devmoto-api` and, in v1, read-only roles. Writes carry an `Idempotency-Key`; review
> writes and approval carry `If-Match` with the review version. Money and quantities are
> decimal strings. Extraction becomes job resources with one id per run. A React and
> TypeScript single-page app in `web/`, built into the image and served under the existing
> CSP, replaces the HTML pages screen by screen, invoice review first; the server, never
> the app, decides what blocks approval.

### 9.2 shop_docs ADR-0022: service APIs and browser apps (draft)
> Worth writing even while Product Portfolio is the only service with an API: it also
> sets how services talk to each other, which every service needs.

> Platform services that offer an operator or machine API do so as OpenAPI 3.1, spec-first
> JSON under `/api/v<n>`, with RFC 9457 problem responses, decimal-string money, cursor
> pagination, `Idempotency-Key` on writes and ETag/If-Match where a resource has a
> version. Browser front ends are served same-origin by the service that owns the data and
> authenticate through that service's server-side OIDC session (BFF); tokens never reach
> the browser and no service enables CORS for its app. Machine clients authenticate with
> Keycloak client credentials, one client per consumer, audience per API, least-privilege
> client roles; secrets in Secrets Manager with retain entries. Domain rules stay in the
> owning service. A service gets its own API only when a consumer needs it; the operator
> app reads other services' data through the service that already owns that view
> (Product Portfolio reads the ingestor's orders read-only).
>
> Services talk to each other in three ways, in this order of preference: events on the
> event bus (ADR-0002, ADR-0014) when another service needs to know that something
> happened; read-only views or tables of the owning service's schema when it needs that
> service's current data in bulk (as Product Portfolio reads the ingestor's orders, and
> `shop_analytics` will read `v_approved_unit_costs`); and the owning service's REST
> `/api/v<n>` with client credentials when it needs a synchronous answer, so person and
> machine callers share one contract, one auth model and the same role, write and audit
> checks. Services do not use gRPC or another RPC protocol; adopting one needs its own ADR,
> justified by frequent, latency-sensitive synchronous calls or streaming between services
> (ConnectRPC, which also speaks HTTP and JSON, is the first candidate then). APIs are
> served with the language's standard HTTP library unless an ADR says otherwise.

### 9.3 shop_keycloak: ADR-0019 amendment (draft)
> The realm adds a `devmoto-api` client scope (audience `devmoto-api`, client-role mapper
> for `devmoto-app` roles) and, per machine consumer, a confidential
> `devmoto-api-<consumer>` client with only the service-account grant and read-only roles;
> `devmoto-app` is unchanged (no service account, no web origins). The postdeploy suite
> checks each API client's token audience, roles and lifetime, that a machine token cannot
> write, and that `devmoto-app` stays as configured.

### 9.4 Amendments in shop_product_portfolio
- **ADR 0009:** extraction runs get ids and a history (`document_job_runs`); the worker
  reports progress by section.
- **ADR 0010:** resolution accepts an expected review version; idempotency for writes
  that had no key.

## 10. Decisions for the owner
Each decision has a recommendation (**R**), the reason for it, and the alternative.

| # | Decision | Recommendation | Why | Alternative |
|---|---|---|---|---|
| D1 | Idempotency for writes that have no key today | **R:** add an `api_idempotency` table, written in the workflow's transaction; `Idempotency-Key` required on every API POST | Retries from a client or proxy are then safe for every write, including correction and line saves | Require keys only where the domain has them, and rely on natural idempotency elsewhere (`Retry` refuses a second retry; identical resolutions aren't rewritten). Corrections and aliases would then be duplicated on retry. |
| D2 | Optimistic concurrency on review writes | **R:** require `If-Match` (the review version) on every API review write; HTML keeps today's check until it retires | Today two reviewers' line saves both succeed, and the last write wins silently | Keep extraction-id only; accept the race (one reviewer today) |
| D3 | Job identity | **R:** a `run` counter plus a `document_job_runs` history (expand-only migration) | A polling client must know which run it watches; re-extract reuses the row today | Expose only the document's current job state, without a job id |
| D4 | Machine clients in v1 | **R:** read-only roles only, and no client created until a named consumer exists | Writes by non-humans change who approves costs; the WAF blocks outside callers anyway | Allow a scoped write (for example upload only) with its own ADR |
| D5 | Session lifetime while the app is open | **R:** keep 12 h absolute, with the expiry banner and state-preserving re-sign-in; no sliding sessions | Matches Keycloak's 12 h maximum; roles stay as of sign-in, as today | Sliding idle expiry (8 h) and a role refresh from Keycloak on each request, which is more moving parts |
| D6 | Catalog sync as a job | **R:** read-only `GET /sync-status` in v1; no trigger | A trigger is a new write and adds Shopify load on demand | An ADR for "run sync now", rate-limited, `admin` only |
| D7 | Showing the invoice beside the lines | **R:** keep the download (sandbox CSP) in v1; decide on a preview after PR 13 | Rendering supplier PDFs in the app's origin is the main XSS surface; a safe preview needs a separate origin or server-side images | Render PDF pages to PNG on the server, shown same-origin |
| D8 | Visual design | **R:** today's tokens, the design-reference page in staging, owner sign-off before PR 13 | Keeps the first screen from waiting on a design project | Commission a design first |
| D9 | Front-end location | **R:** `web/` in shop_product_portfolio | Atomic changes, one image, one test harness | A new `shop_app` repository (more reasonable once a second service has screens) |
| D10 | End-to-end runner | **R:** keep go-rod | Same harness, one `make verify`, the matrix test keeps working | Playwright, with a Node-driven server and matrix references outside Go |
| D11 | `make verify` needs Node | **R:** yes: `web-verify` inside `make verify`, Node pinned; `verify-go` for Go-only work | "make verify passes" must cover what ships | Keep Node out of `make verify` and run it only in CI |
| D12 | Web framework for the API | **R:** none: standard `net/http` with `oapi-codegen` (`std-http`) and `kin-openapi` validation | The route table, its middleware and `TestRoutes_MutationSurface` already run on `net/http`; generated code covers binding and validation; fewer dependencies in a public repo | Gin or Echo (a second router and middleware chain, rebuilt enforcement, JSON-number binding); `chi` if a router library is ever wanted, since it keeps `net/http` handlers |

**Risks:**
1. **A logic move changes a displayed value.** Steps 2–3 move rules that decide what a
   reviewer sees. Mitigation: those PRs change no browser test. Any expectation that has
   to change is a stop-and-ask.
2. **Two UIs during the migration.** The same review can be edited in HTML and in the SPA
   at once. Mitigation: D2 on the API side; the SPA review shows only after PR 13; the
   HTML review retires in the next PR.
3. **Node supply chain in a public repository.** Mitigation:
   - lockfile with `npm ci --ignore-scripts`;
   - Dependabot is already applied by `github_policy-as-code`;
   - few dependencies;
   - trufflehog unchanged.
4. **Session expiry loses work.** Mitigation: the banner, saving state on 401, and saving
   each field as it changes (most work is already saved).
5. **CSP regressions from a library.** Mitigation: the CSP-violation check in the browser
   suite fails the build.

## 11. The agent map change (proposed)
The **API and App Front End** agent works in **shop_product_portfolio**, split from the
Product Portfolio Agent by path.

| | Product Portfolio Agent | API and App Front End Agent |
|---|---|---|
| Owns | domain packages, migrations, workers, `internal/web` HTML, `AllowedOperatorWrites`, ADRs 0001–0011 and their amendments | `api/openapi.yaml`, `internal/api`, `internal/spa`, `web/`, `AllowedAPIWrites`, ADR 0012, the Dockerfile's web stage, SPA rows in the acceptance matrix |
| Decides | what is allowed and what blocks approval | how it is exposed and shown |
| Hands to the other | new domain functions the API needs | a request for a domain change, or for a new workflow (an ADR by the Product Portfolio Agent) |

- **The domain moves** in section 1 (steps 2–4) are Product Portfolio Agent PRs. The API
  agent requests them and does not make them itself.
- **A change to `AllowedOperatorWrites`** is always a Product Portfolio Agent change, with
  an ADR.
- **Hand-offs:**
  - **Identity:** API clients and scope;
  - **Deployment:** `API_ENABLED`, promotions, CNP;
  - **Infrastructure:** the WAF or edge, only if external machine clients are approved.

The proposed row and section are in this PR's change to
[`agent-topology.md`](../agent-topology.md), still marked **proposed** until the owner
accepts the plan.
