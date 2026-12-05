# 0001 — Conformance harness shape

## Context

M0 requires a test harness that loads every case from the vendored W3C XML
Conformance Test Suite catalog and runs it, printing the pass count per
category. Cases expected to fail for now are listed in
`Tests/Conformance/expected-failures.txt`, one case ID and reason per line,
never skipped silently; the harness fails if a listed case starts passing, so
the list only ever shrinks.

## Decision

- `ConformanceCatalog` (in the `XML` library) loads the catalog: it parses
  `xmlconf.xml` with the internal `MiniXML` reader, resolves the external
  general entities declared in its internal subset, walks each profile file,
  and tracks the `xml:base` stack so each `TEST`'s `URI` resolves to a real
  file. It yields one `ConformanceCase` per `TEST` element (2585 in
  xmlts20130923).
- `ConformanceHarness` runs a `ConformanceParser` (a protocol with one
  method) over all cases. A non-validating processor must **parse** every
  `valid` and `invalid` case and **reject** every `not-wf` and `error` case.
  Outcomes are `parsed`, `rejected(message)`, or `notImplemented`;
  `notImplemented` matches nothing, so a missing parser can never count as
  passing.
- `check()` compares the results against the expected-failures list and
  reports two kinds of violation: an unlisted case that failed, and a listed
  case that now passes.
- The `XMLConformance` executable target runs the harness with the current
  parser (M0: `NoParser`) and prints per-category counts; `scripts/check.sh`
  runs it (skipped under `--quick`).
- `expected-failures.txt` lines are `id: reason`; `#` lines and blank lines
  are ignored.

## Consequences

- The harness lives in the library so the executable and the tests share it.
- `MiniXML` is an internal reader used only for the catalog; it is not the
  public parser and must not be mistaken for it.
- When the real parser lands (M1+), `NoParser` in the executable is replaced
  by the real parser and the expected-failures list starts to shrink.
