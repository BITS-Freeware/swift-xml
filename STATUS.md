# Status

- **Current milestone:** M3 (DTDs, entities and validity) — starting.
- **Last done:** M2 namespace well-formedness (2026-12-06): enforce the Namespaces-in-XML-1.0 well-formedness constraints so all 14 in-scope `NS1.0` not-wf cases are rejected (QName syntax, reserved xml/xmlns prefixes+URIs, unbound prefixes, 1.1-style unbinding, attribute uniqueness by expanded name, PI-target colon). Namespace processing is gated on a new `namespaceAware` flag (harness sets it from the catalog's `NAMESPACE` attr). Conformance 1425/2312 (not-wf 1326/1326 — all not-wf now pass); 887 expected failures, harness consistent. **M2 is complete:** every non-DTD `not-wf` case is rejected (1326/1326) and there are no non-DTD `valid` cases (all 729 in-scope valid cases use a DOCTYPE, which is M3).
- **Next step:** M3 — parse DOCTYPE/internal subset, general + parameter entities, and validity; make the 729 valid cases parse and the 229 invalid cases reject. Start with the DOCTYPE/internal-subset scanner and entity resolution.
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
