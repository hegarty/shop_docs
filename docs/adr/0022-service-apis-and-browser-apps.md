# ADR-0022: Service APIs, browser apps, and how services talk to each other

## Status
**Accepted (2026-12-30)** by the owner, with every recommendation of the plan
[`plans/api-and-app-frontend.md`](../plans/api-and-app-frontend.md) (shop_docs#35),
decisions D1–D12. Nothing is built yet. Product Portfolio is the first service to follow
it, under its own ADR 0012. Extends ADR-0002, ADR-0014 and ADR-0019.

## Context
- **What the owner wants:** the services exposed as APIs, used by an app-style front end
  and by other clients.
- **How services connect today:**
  - **in the browser:** server-rendered pages, the only operator interface (Product
    Portfolio);
  - **between services:** no service calls another synchronously. They share data
    through read-only access to the owning service's tables (Product Portfolio reads the
    ingestor's orders) and, as decided but not yet built, events (ADR-0002, ADR-0014).
- **Questions this settles:** without a platform rule, each service would choose its own
  API style and auth, and its own way of talking to other services. Two were asked
  directly:
  - whether to use a web framework such as Gin;
  - whether to use gRPC between services and REST for clients.

## Decision
1. **API shape.**
   - **Format:** a service that offers an operator or machine API does so as JSON under
     `/api/v<n>`, described by a hand-written OpenAPI 3.1 document that is the source of
     truth. Server and client code is generated from it, and CI fails when the code, the
     spec or the service's route table disagree.
   - **Errors:** RFC 9457 problem responses.
   - **Money and quantities:** exact decimal strings, never JSON numbers.
   - **Lists:** cursor pagination.
   - **Writes:** every write takes an `Idempotency-Key`. ETag and `If-Match` apply where a
     resource has a version.
   - **Versioning:** a breaking change gets a new version, and the old one stays up until
     its last client moves.
2. **No web framework.** APIs are served with the language's standard HTTP library (in
   Go, `net/http`), with generated server code and spec-based validation, unless an ADR
   says otherwise.
3. **Browser apps are same-origin.**
   - **Serving:** a front end is served by the service that owns its data, on that
     service's host, through the service's server-side OIDC session (a backend for the
     front end, ADR-0019).
   - **Tokens and cookies:** tokens never reach the browser. The browser holds only an
     HttpOnly, Secure, host-only session cookie.
   - **Writes:** they carry a CSRF header and are checked for same origin.
   - **CORS:** no service enables it for its app.
4. **Machine clients use client credentials.**
   - **Clients:** one confidential Keycloak client for each consumer, with an audience
     for each API.
   - **Roles:** least-privilege client roles, read-only unless an ADR grants a write.
   - **Secrets:** each client secret lives in Secrets Manager, with an `eks-lifecycle`
     retain entry in the same change.
   - **The same API:** machine clients call the same API as the app, with the same
     authorization, audit and write rules.
5. **How services talk to each other**, in this order of preference:
   1. **events** on the event bus (ADR-0002, ADR-0014), when another service needs to
      know that something happened;
   2. **read-only views or tables** in the owning service's schema, when another service
      needs that service's current data in bulk. For example, Product Portfolio reads the
      ingestor's orders, and `shop_analytics` will read `v_approved_unit_costs`;
   3. **the owning service's REST API** with client credentials (point 4), when a
      synchronous answer is needed.

   Services do not use gRPC or another RPC protocol. Adopting one needs its own ADR,
   justified by frequent, latency-sensitive synchronous calls or streaming between
   services. ConnectRPC, which also speaks HTTP and JSON, is the first candidate then.
6. **Rules stay in the owning service.** Whatever decides what is allowed (approval
   checks, extraction rules, the enumerated operator writes) runs on the server. A front
   end or client displays results and sends decisions; it never decides what is allowed.
7. **APIs only when needed.** A service gets an API only when something consumes it. The
   operator app reads other services' data through the service that already owns that
   view. The ingestor has no API, because Product Portfolio serves its orders read-only.

## Alternatives considered
- **gRPC between services, REST for clients:**
  - each operation would be described twice (protobuf and OpenAPI), or translated by a
    gateway;
  - the write, role and audit checks would have to be built a second time;
  - browsers still can't call gRPC without a proxy;
  - no synchronous calls between services exist for it to make faster.
- **A web framework (Gin, Echo):** the standard library has routed by method and path
  since Go 1.22. A framework would add a second router and middleware chain, rebuilt
  enforcement of the route table, and JSON-number binding that works against decimal
  money.
- **A separate front-end origin with CORS and tokens in the browser:** it would widen
  what an XSS can steal and needs CORS. The BFF keeps the existing sign-in and session
  design.
- **Code-first specs:** a spec generated from handlers is easy to forget. Spec-first with
  generated code makes a missing handler a compile error.

## Consequences
- **Product Portfolio:** it follows this ADR through its ADR 0012. The plan's section 8
  orders the work.
- **Identity:** Keycloak gains an API client scope, and later, clients for machine
  consumers (ADR-0019 amendment of 2026-12-30).
- **An external machine client** also needs the edge source allow-list widened, which is
  an owner decision (ADR-0019, "Source allow-list").
- **A synchronous call between services** is a REST call with a client-credentials token,
  so the caller needs its own Keycloak client and a network-policy rule. That cost
  deliberately pushes cross-service needs toward events and read-only views.
- **Revisit** this ADR when a second service needs screens (a shared front-end
  repository may then pay for itself), or when calls between services become frequent
  enough to justify RPC.
