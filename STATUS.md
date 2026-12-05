# Status

- **Current milestone:** M0 (skeleton and CI)
- **Last done:** M0 complete (2026-12-05): package `XML`, `scripts/check.sh`, CI on ubuntu-latest + macos-latest, vendored suite (2585 cases), catalog loader, conformance harness + runner, `expected-failures.txt` (all 2585 cases, "no parser yet").
- **Next step:** M1 — characters and the scanner (encoding detection, line-end normalization, Char/Name/NameStartChar, comments, PIs, CDATA, character references, XML declaration; errors with line/column/byte offset).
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
