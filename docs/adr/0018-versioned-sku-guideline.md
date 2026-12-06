# ADR-0018: The SKU guideline is a versioned platform document; tools gate on its ambiguities

## Status
Accepted (2026-12-06).

## Context
The DevMoto SKU Construction Standard (v1.1, October 2026) is used by people and now by
software (`shop_product_portfolio`'s SKU reservation workflow). A reservation must be
traceable to the rules that produced it, and the written rules disagree in places with
the live catalog and with their own examples.

## Decision
- The guideline lives in `shop_docs/docs/sku-guideline/` as HTML editions: immutable
  `versions/v<x>.html`, a stable `current.html`, and `CURRENT` naming the version. A CI
  check keeps `current.html` equal to the named edition and published editions present.
- Software implements exactly one version, shows it, and stores it on every reservation.
  Changing the guideline and the implementing code is one coordinated change.
- **Examples are evidence, not rules.** Where the text is silent, ambiguous, or conflicts
  with existing catalog data, a new edition records an *open decision*; tools may preview
  but must not reserve SKUs that depend on it. Closing a decision needs an owner and date.
- The uniqueness comparison is the strictest reading (case- and whitespace-insensitive,
  against every SKU ever observed), which blocks nothing any reading would allow.
- Imported SKUs are never altered by software.

## Consequences
- v1.2 (2026-12-06) corrects stale examples, documents legacy patterns and opens
  decisions D1–D5. Reservations needing D1–D4 (extra fitment codes, multi-model order,
  1PK, other vendor prefixes) are blocked until the owner decides.
- Bulk SKU remapping (guideline §8) remains a separate, approved operations process; no
  tool here applies mappings.
