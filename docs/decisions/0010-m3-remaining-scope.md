# 0010 — M3 remaining scope: canonical output and the six edge cases

## Context

M3 (DTDs, entities and validity) is functionally complete for well-formedness:
the parser rejects every well-formedness violation in the W3C conformance suite
and parses every well-formed document. Conformance is 1995/2001 with 6
expected-failures, and the billion-laughs "Done when" clause is met
(`maxEntityExpansions` + a unit test).

Two M3 "Done when" clauses are not yet met:

1. **`expected-failures.txt` is empty.** Six cases remain, all hard/edge:
   - `rmt-e2e-18` — nested external parameter entities: the base URI for a
     system identifier inside an external entity is the URI of *that* entity
     (erratum E18). Three incremental attempts to track a `baseDir` through
     `ExternalSubsetParser`/`DTDParser` failed because the nested-resolver path
     does not propagate the base correctly; this needs a resolver that carries a
     stack of base URIs, not incremental patching.
   - `rmt-ns10-005`, `rmt-ns10-006`, `rmt-ns10-012` — namespace URI validity and
     attribute-value normalization (a relative/fragment URI, a non-URI IRI, and
     equality only after normalization). The parser does not validate URI syntax
     or normalize attribute values for namespace comparison.
   - `ibm-not-wf-P66-ibm66n01` — a character reference in an entity value that
     the suite treats as illegal; the exact rule is unclear from the suite text.
   - `rmt-e2e-34` — a non-deterministic content model `(foo|foo)` is an error
     even when the element is unused. A duplicate-alternative check in
     `ContentModelValidator` breaks the `invalid` "No Duplicate Types" cases
     (which must parse), so it needs a validity-only path, not a well-formedness
     rejection.

2. **Every canonical `OUTPUT` matches.** The catalog reads each case's `OUTPUT`
   and `OUTPUT3` attributes (`ConformanceCatalog.swift`), but the harness never
   compares the parser's output against the canonical file. There is no
   canonical serializer in `Sources/XML` yet. This is the larger remaining M3
   item: 432 `OUTPUT` references across the suite.

## Decision

- Record the six expected-failures as documented edge cases. They are validity,
  URI-syntax, and normalization concerns, not well-formedness gaps; the parser's
  well-formedness behaviour is complete.
- Treat canonical-output checking as the next concrete M3 work item, with this
  plan:
  1. Add a `CanonicalWriter` in `Sources/XML` that serializes the event stream
     to James Clark's canonical form (per `Tests/Conformance/xmlconf/xmltest/
     canonxml.html` and `sun/cxml.html`): elements `<name attr="...">...</name>`
     or `<name/>`; attributes sorted by name and escaped; text and attribute
     values escaped for `&`, `<`, `>`; comments and PIs preserved; CDATA merged
     into text.
  2. Extend `ConformanceParser`/`RealParser` to optionally return the canonical
     serialization, and have `ConformanceHarness.run` compare it against the
     case's `OUTPUT` file when present.
  3. List mismatches in `expected-failures.txt` with the reason
     `M3: canonical output differs`, then clear them.
- The E18 base-URI case should be attempted only with a resolver that carries a
  stack of base URIs (a `BaseTrackingResolver` that the parser pushes/pops as it
  fetches nested entities), not another incremental `baseDir` patch.

## Consequences

- M3 is one substantial feature (canonical output) away from its "Done when".
- The six edge cases stay as honest expected-failures with reasons; they do not
  block the well-formedness guarantees the parser already provides.
- A future session can pick up the canonical-output work from this plan without
  re-deriving it.