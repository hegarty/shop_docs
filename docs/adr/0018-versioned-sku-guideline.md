# ADR-0018: The SKU guideline is a versioned platform document; tools gate on its ambiguities

## Status
Accepted (2026-12-06). Amended 2026-12-15 (v1.3: existing SKUs frozen; D1–D5 closed).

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
- ~~Bulk SKU remapping (guideline §8) remains a separate, approved operations process; no
  tool here applies mappings.~~ Superseded by the amendment below.

## Amendment 2026-12-15: existing SKUs are frozen (guideline v1.3)
- The 3PL uses the existing SKUs, so the owner decided that no existing SKU is ever
  changed. The guideline governs new SKUs only; its mapping and migration workflow
  (v1.1 §7, §8, §14) is retired, and there is no bulk remapping process.
- The owner closed D1–D5 on 2026-12-15 (v1.3 §16). The reservation workflow no longer
  gates on them: inputs they covered are either valid or rejected under a written rule.
- The gating mechanism stays for future open decisions.
- Barcodes (GS1 GTINs) are separate from SKUs; v1.3 §18 states the boundary, and their
  allocation is a separate decision.
