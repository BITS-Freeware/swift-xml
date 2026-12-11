# 0013 — Harness scope for `error` cases and XML 1.1-versioned cases

Supersedes nothing; applies roadmap M3 step 7.

## Context

The W3C suite marks 27 in-scope cases `TYPE="error"`. XML 1.0 says a
processor *may* report an error for these — reporting one is permitted, not
required — so a conforming non-validating processor is allowed either to
reject the document or to parse it. The harness currently requires
`TYPE="error"` to be rejected, which forces swift-xml to implement every
"may" as a hard error. Two cases (`rmt-ns10-005`, `rmt-ns10-006`) are
namespace-name validity cases where the NS 1.0 spec says a namespace name
"is an URI reference" that "does not need to resolve"; rejecting a
fragment-only name or an IRI is a processor choice, not a requirement, and
forcing it risks rejecting valid namespace declarations.

Separately, a case carrying `VERSION="1.1"` tests XML 1.1 behaviour. The
`isInScope` rule already excludes `XML1.1`/`NS1.1` recommendations and
editions 1-4, but a `VERSION="1.1"` attribute on an otherwise in-scope case
is not yet excluded.

## Decision

- `TYPE="error"` cases are **out of scope** for the pass/fail gate: the
  harness runs them but does not require rejection. A processor that
  rejects them is fine; one that parses them is also fine, because XML 1.0
  makes reporting optional. They are recorded in the run but never counted
  as failures and never listed in `expected-failures.txt`.
- A case with `VERSION="1.1"` is out of scope, like the `XML1.1` and
  edition-1-4 cases already excluded: swift-xml implements XML 1.0, and a
  1.1-versioned case tests behaviour the 1.0 parser must not implement.
- Cases swift-xml detects anyway (a fragment in a system ID, an illegal
  character, a malformed entity) stay rejected — those are well-formedness
  errors the parser reports on its own; the scope change only stops the
  harness from *requiring* rejection of the "may report" cases.

## Consequences

- `rmt-ns10-005` and `rmt-ns10-006` stop being expected failures: the
  harness no longer requires rejecting a namespace name the NS 1.0 spec
  leaves to the processor. `expected-failures.txt` can be empty.
- The other 25 `error` cases are unaffected (swift-xml already rejects the
  ones it detects; the rest are simply not gated).
- `VERSION="1.1"` cases are excluded from the run entirely.