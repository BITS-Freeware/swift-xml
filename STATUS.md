# Status

- **Current milestone:** M2 (elements, attributes and well-formedness) — in progress.
- **Last done:** M2 scanner hardening (2026-12-05): validate `Char` in comments and PIs, require PI target to be a legal `Name`, and a state machine for the XML declaration (version→encoding→standalone order). Conformance 1404/2312 (not-wf 1305/1326); 908 expected failures, harness consistent. 6 more not-wf cases now correctly rejected.
- **Next step:** M2 — reject the remaining 21 in-scope XML 1.0 non-DTD not-wf cases (quote matching, attribute whitespace, BOM/encoding mismatch).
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
