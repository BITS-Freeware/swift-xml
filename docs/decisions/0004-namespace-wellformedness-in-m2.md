# 0004 — Namespace well-formedness is enforced in M2

## Context

M2's "Done when" (ROADMAP) is: "every `not-wf` case in the suite that does
not involve a DTD is rejected and every such `valid` case parses." Decision
0003 fixes the gate's scope to the in-scope cases (recommendation starts with
`XML1.0` or `NS1.0`).

After the XML 1.0 well-formedness work, the only remaining non-DTD `not-wf`
failures are 14 `NS1.0` cases:

- QName syntax: `rmt-ns10-013` (multiple colons), `014` (colon at end),
  `015` (colon at start), `016` (`xmlns:` attribute name), `042` (colon in a
  PI target).
- Namespace binding: `023` (1.1-style unbinding `xmlns:a=""`), `025`
  (unbound element prefix), `026` (unbound attribute prefix), `029`
  (declaring the `xml` prefix), `030` (binding another prefix to the xml
  namespace), `031`/`032` (declaring the `xmlns` prefix), `033` (binding
  another prefix to the xmlns namespace), `036` (two attributes with the same
  expanded name).

M4 is where namespace *processing* lives: resolving prefixed names to
`(namespace URI, local name)` pairs and emitting them. But the 14 cases above
are *well-formedness* constraints — a document that violates them is not
well-formed and must be rejected — not validity or resolution concerns.

## Decision

- M2 enforces the namespace *well-formedness* constraints (QName syntax,
  reserved prefixes and namespaces, unbound prefixes, 1.1-style unbinding,
  and attribute uniqueness by expanded name) so that all 14 `NS1.0` `not-wf`
  cases are rejected.
- M2 does **not** resolve prefixed names to `(namespace URI, local name)`
  pairs in the event model; that is M4. The parser tracks the namespace
  scope only far enough to check the well-formedness constraints.
- The reserved URIs are the two fixed ones from Namespaces in XML 1.0:
  `http://www.w3.org/XML/1998/namespace` (xml) and
  `http://www.w3.org/2000/xmlns/` (xmlns).
- Namespace processing is gated on a `namespaceAware` flag in
  `XMLParserConfig` (default `true`). The conformance harness sets it from the
  catalog's `NAMESPACE` attribute: cases with `NAMESPACE='no'` are
  Name-production tests where names are plain **Names** (colons are legal
  NameChars), so the QName-structure and namespace-binding checks are skipped
  and names are validated only as Names. All 14 not-wf cases above have
  `NAMESPACE` defaulting to `yes`, so they are namespace-aware and rejected.

## Consequences

- M2's "Done when" is met once all 14 cases are rejected and the harness is
  consistent with `expected-failures.txt`.
- M4 builds on the same scope tracking to add resolution; the well-formedness
  checks stay in place.
- The event model's `name` field remains the raw (possibly prefixed) name in
  M2; M4 changes what a "resolved" name means.
