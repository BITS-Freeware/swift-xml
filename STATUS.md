# Status

- **Current milestone:** M2 (elements, attributes and well-formedness) — in progress.
- **Last done:** M2 XML declaration parsing (2026-12-05): `readXMLDecl` validates version (1.0), encoding and standalone pseudo-attributes, allowing the whitespace the spec permits around pseudo-attributes and `=`; a `<?xml ...?>` PI not at byte 0 is rejected (reserved `xml` target). Conformance 1398/2312 (not-wf 1299/1326); 914 expected failures, harness consistent. 39 more not-wf cases now correctly rejected.
- **Next step:** M2 — reject the remaining 27 in-scope XML 1.0 non-DTD not-wf cases (quote matching, attribute whitespace, BOM/encoding mismatch).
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
