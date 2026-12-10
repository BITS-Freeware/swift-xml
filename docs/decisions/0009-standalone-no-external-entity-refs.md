# 0009 — Enforce the No External Entity References WFC (standalone)

## Context

XML §3.1 (No External Entity References WFC) says a document with
`standalone="yes"` must not reference an entity declared in the external
subset. The parser previously ignored the `standalone` pseudo-attribute
entirely: it read the XML declaration but discarded `standalone`, and it had
no record of which entities came from the external subset. As a result the
three conformance cases in the `Entity-Declared` profile that exercise this
WFC (a standalone document referencing an external entity) were being
accepted when they must be rejected.

## Decision

- `Scanner.readDecl` now returns `(version, standalone)`; a new
  `readXMLDeclFull()` exposes both while `readXMLDecl()` keeps its old
  version-only signature.
- `XMLParser` records the `standalone` value from the XML declaration and the
  set of general-entity names introduced by the external subset (the
  external subset's entities minus the internal subset's).
- When resolving a named entity, if `standalone == "yes"` and the name is in
  that external set, the parser throws `.badExternalEntity`.

## Consequences

- The three `Entity-Declared` standalone cases are now correctly rejected;
  the conformance total rises and the expected-failures list shrinks.
- Internal-subset entities are unaffected (they are not in the external set),
  so `standalone="yes"` documents that use only internal entities still parse.
- **Known limitation (separate gap, out of scope here):** the DOCTYPE parser
  only supports the external-subset *identifier* appearing **before** the
  internal subset (`<!DOCTYPE root SYSTEM "x" [ ... ]>`). The alternative
  order — internal subset first, then the external identifier
  (`<!DOCTYPE root [ ... ] SYSTEM "x">`) — is also legal XML but is rejected
  with "expected > to close DOCTYPE". This does not affect any current
  conformance case (they all use the identifier-first form) and is tracked as
  a follow-up.
