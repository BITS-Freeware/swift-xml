# Status

- **Current milestone:** M2 (elements, attributes and well-formedness) — in progress.
- **Last done:** M2 encoding-declaration well-formedness + CDATA Char check (2026-12-05): `Encoding.detectValidated` rejects a BOM/declaration mismatch (`.badEncoding`) and an unsupported declared encoding (`.unsupportedEncoding`), reading the declaration in the BOM's encoding (e.g. UTF-16); `readCDATA` enforces the `Char` production; a trailing PI after the root is validated so a second XML declaration is rejected (`.badPI`). Conformance 1411/2312 (not-wf 1312/1326); 901 expected failures, harness consistent. 5 more not-wf cases now correctly rejected.
- **Next step:** M2 — reject the remaining 19 in-scope XML 1.0 non-DTD not-wf cases (quote matching, attribute whitespace, and the rest of the not-wf gap).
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
- 2026-12-05: M2 — encoding-declaration well-formedness (`detectValidated`), CDATA `Char` check, trailing-PI validation; 5 not-wf cases now pass (conformance 1411/2312, 901 expected failures); 158 unit tests pass.
