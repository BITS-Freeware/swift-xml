# Status

- **Current milestone:** M2 (elements, attributes and well-formedness) — in progress.
- **Last done:** M2 well-formedness hardening (2026-12-05): conformance gate scoped to XML 1.0 + NS 1.0 (ADR 0003, 2312 in-scope cases); `isChar` validation in text and attribute values; literal `]]>` rejected in text; gate now runs the real parser (moved `RealParser` into the library, shared by CLI and test). Conformance 1359/2312 (not-wf 1260/1326); 953 expected failures, harness consistent. 41 of the 93 in-scope XML 1.0 non-DTD not-wf cases now correctly rejected.
- **Next step:** M2 — reject the remaining 52 in-scope XML 1.0 non-DTD not-wf cases (XML declaration ordering/whitespace, quote matching, attribute whitespace, reserved `xml` PI target, BOM/encoding mismatch).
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
