# Status

- **Current milestone:** M2 (elements, attributes and well-formedness) — in progress.
- **Last done:** M2 core (2026-12-05): pull parser emits element start/end with attributes, self-closing tags, comments and PIs in prolog and body; attribute value normalization; well-formedness checks (mismatched end tag, content after root, nesting/attribute limits); `XMLEvent` made `Equatable` via `XMLAttribute`. 28 new parser tests; 134 total, all passing.
- **Next step:** M2 — verify the conformance suite moves off 0/2585 as valid cases start passing; then push/pull event APIs and the lightweight tree.
- **Blocked on:** nothing.

## Starting pass counts (M0, 2026-12-05)

No parser exists yet, so every case fails by design; the run is consistent with `expected-failures.txt`.

```
Conformance suite: 2585 cases
  error: 0/33
  invalid: 0/242
  not-wf: 0/1498
  valid: 0/812
  total: 0/2585
OK: consistent with expected-failures.txt (2585 listed)
```

## Needs the Maintainer

- Nothing yet.

## Log

- 2026-12-05: repository set up with README, AGENTS, ROADMAP and STATUS.
- 2026-12-05: M0 done — catalog loader, harness, runner, expected-failures list, CI; check.sh green locally (0/2585, as expected).
- 2026-12-05: M1 done — error type, productions, encoding layer, scanner, and 106 unit tests (productions, encoding, scanner); check.sh green locally.
