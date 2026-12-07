# Status

- **Current milestone:** M3 (DTDs, entities and validity) — starting.
- **M2 done:** M2 namespace well-formedness (2026-12-06): enforce the Namespaces-in-XML-1.0 well-formedness constraints so all 14 in-scope `NS1.0` not-wf cases are rejected (QName syntax, reserved xml/xmlns prefixes+URIs, unbound prefixes, 1.1-style unbinding, attribute uniqueness by expanded name, PI-target colon). Namespace processing is gated on a new `namespaceAware` flag (harness sets it from the catalog's `NAMESPACE` attr). Conformance 1425/2312 (not-wf 1326/1326 — all not-wf now pass); 887 expected failures, harness consistent. **M2 is complete:** every non-DTD `not-wf` case is rejected (1326/1326) and there are no non-DTD `valid` cases (all 729 in-scope valid cases use a DOCTYPE, which is M3).
- **Last done:** M3 — external DTD subsets: PUBLIC public-ID `[` rejected (not-wf-sa-085); INCLUDE/IGNORE conditional sections now balance (`skipIgnoreContents` starts depth=1 after outer `<![` consumed); not-wf p63fail2/p64fail2 now rejected. Stale entries removed from expected-failures.txt (valid-not-sa-030, o-p61pass1, o-p64pass1, ibm-valid-P30-ibm30v02, o-p28pass4, ibm-valid-P30-ibm30v01, ibm-valid-P32-ibm32v02, o-p30pass1).
- **Next step:** M3 — external DTD subsets. The uncommitted work parses the internal subset and DTD-backed entity resolution, but skips external subsets (SYSTEM/PUBLIC files), so 19 not-wf cases that were previously rejected (as "DOCTYPE not supported") are now wrongly accepted. Need: (1) opt-in `ExternalEntityResolver` protocol + harness resolver that serves suite files, (2) external-subset parsing with conditional sections (INCLUDE/IGNORE), (3) EntityValue constraints (no `%`/`&` in internal values), (4) PE-reference rules, (5) TextDecl for external entities, (6) no-DOCTYPE-in-external-entity rule, (7) DOCTYPE public-ID constraint.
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
- 2026-12-06: M2 done — namespace well-formedness for the 14 NS1.0 not-wf cases (QName syntax, reserved prefixes/URIs, unbound prefixes, 1.1-style unbinding, expanded-name attribute uniqueness, PI-target colon); `namespaceAware` flag; conformance 1425/2312, not-wf 1326/1326; 887 expected failures. All non-DTD not-wf rejected; no non-DTD valid cases exist (all 729 valid use a DOCTYPE = M3). M3 starts.
