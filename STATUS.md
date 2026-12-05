# Status

- **Current milestone:** M1 (characters and the scanner) — done.
- **Last done:** M1 complete (2026-12-05): encoding detection + decoders (UTF-8, UTF-16, ISO-8859-1, US-ASCII), line-end normalization in the scanner, Char/Name/NameStartChar/NameChar productions, comments, PIs, CDATA, character references, XML declaration; errors carry line/column/byte offset. 106 unit tests, all passing.
- **Next step:** M2 — elements, attributes and well-formedness (start/end/empty tags, attribute value normalization, well-formedness constraints, pull and push event APIs).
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
