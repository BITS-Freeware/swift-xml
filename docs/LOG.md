# Log (older entries)

Older per-push log lines moved here from STATUS.md (2026-12-10).

- 2026-12-09: M3 — conditional-section-name PE expansion (internal-subset PE values); 41 stale expected-failures removed; conformance 1789/2002.
- 2026-12-08: M3 — external general entity splicing (resolver + in-place parse + recursion guard); text-declaration validation (no `standalone`, version must match document); 18 stale expected-failures removed; conformance 1748/2002.
- 2026-12-08: M3 failures grouped into 14 causes (`docs/M3-failures.md`); "How to do M3" added to ROADMAP; `--failures` flag on the conformance runner.
- 2026-12-08: M3 — DTD content-model validator rewritten (recursive groups, #PCDATA rules); 17 stale expected-failures removed; conformance 1695/2002.
- 2026-12-08: M3 — parameter-entity DTD parsing: space before '%' required, illegal char in entity values rejected, attribute-default parameter-entity expansion; stale entries removed (300 listed); conformance 1702/2002.
- 2026-12-08: M3 — undefined entities in internal entity values rejected (CDATA/predefined refs skipped); 2 stale entries removed; conformance 1660/2002.
- 2026-12-08: M3 — PUBLIC/SYSTEM IDs: whitespace required between them, '[' rejected in PUBLIC IDs; 5 stale entries removed; conformance 1658/2002.
- 2026-12-07: M3 char-ref fixes — double-advance removed, char-ref overflow guard, lowercase-x only; stale expected-failures removed (389 listed); conformance 1613/2002; harness OK.
- 2026-12-08: M3 — circular internal-entity detection + bare '&' in ATTLIST default rejection; harness OK (349 listed); conformance 1653/2002.
- 2026-12-05: repository set up with README, AGENTS, ROADMAP and STATUS.
- 2026-12-05: M0 done — catalog loader, harness, runner, expected-failures list, CI; check.sh green locally (0/2585, as expected).
- 2026-12-05: M1 done — error type, productions, encoding layer, scanner, and 106 unit tests (productions, encoding, scanner); check.sh green locally.
- 2026-12-05: M2 — encoding-declaration well-formedness (`detectValidated`), CDATA `Char` check, trailing-PI validation; 5 not-wf cases now pass (conformance 1411/2312, 901 expected failures); 158 unit tests pass.
- 2026-12-07: M3 unquoted-default fix (2 stale entries removed).
- 2026-12-07: M3 content-model-operator whitespace rejection (6 stale entries removed).
- 2026-12-07: M3 content model rejects leading operator (ibm47n01/02/03/04/05, o-p47fail3, ibm45n03/04); 8 stale entries removed.
- 2026-12-07: M3 internal entity value validation — bare % rejected, bare & rejected (numeric char refs and named entity refs allowed).
- 2026-12-07: M3 internal-subset `]` fix — 258 newly-parseable cases re-evaluated; 157 stale entries removed, 101 added; 823 expected-failures, harness OK.
- 2026-12-06: M2 done — namespace well-formedness for the 14 NS1.0 not-wf cases (QName syntax, reserved prefixes/URIs, unbound prefixes, 1.1-style unbinding, expanded-name attribute uniqueness, PI-target colon); `namespaceAware` flag; conformance 1425/2312, not-wf 1326/1326; 887 expected failures. All non-DTD not-wf rejected; no non-DTD valid cases exist (all 729 valid use a DOCTYPE = M3). M3 starts.
