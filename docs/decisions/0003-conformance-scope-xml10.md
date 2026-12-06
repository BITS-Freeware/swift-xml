# 0003 — Conformance scope: XML 1.0 only

## Context

The vendored W3C XML Conformance Test Suite (xmlts) contains cases for
several recommendations. In this repository the catalog yields 2585 cases,
of which 273 are marked `RECOMMENDATION="XML1.1"` or `RECOMMENDATION="NS1.1"`
(169 not-wf, 78 valid, 13 invalid, 5 error, plus a few NS 1.1).

`swift-xml` is, by the ROADMAP, a parser for **XML 1.0 (Fifth Edition)** and
**Namespaces in XML 1.0 (Third Edition)** only. XML 1.1 changes the
well-formedness rules — most notably it makes the C0 control characters
U+0000–U+0008, U+000B, U+000C, U+000E–U+001F and DEL U+007F *legal* where
XML 1.0 forbids them. A correct XML 1.0 parser therefore *must reject* some
documents that XML 1.1 accepts as well-formed, and the two specs disagree on
which `not-wf` cases are well-formed. Holding a 1.0 parser to the 1.1 cases
is impossible: those cases can never pass, and M3's "Done when" requires
`expected-failures.txt` to be empty.

## Decision

- The conformance gate runs only the XML 1.0 and Namespaces-in-XML-1.0
  cases. A case is **in scope** when its `RECOMMENDATION` attribute starts
  with `XML1.0` or `NS1.0` (this covers the errata variants
  `XML1.0-errata2e/3e/4e` and `NS1.0-errata1e`). Cases whose recommendation
  starts with `XML1.1` or `NS1.1` are **out of scope** and are not run.
- `ConformanceHarness.run` skips out-of-scope cases; they do not appear in
  the per-category counts and are not checked against the expected-failures
  list.
- The 273 out-of-scope case IDs are removed from
  `Tests/Conformance/expected-failures.txt` (the list only ever shrinks, and
  these cases are no longer part of the gate).

## Consequences

- The suite the gate reports on is 2312 cases (2585 − 273).
- M2's "Done when" ("every `not-wf` case that does not involve a DTD is
  rejected and every such `valid` case parses") is evaluated over the in-scope
  cases only.
- If a future milestone adds XML 1.1 support, the scope predicate is the only
  thing to change, and the out-of-scope IDs would be re-added to the
  expected-failures list at that point.
