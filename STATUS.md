# Status

- **Current milestone:** M9 (close the gaps, 0.2.0); see ROADMAP.md. M0 to M8 done, v0.1.0 tagged.
- **M2 done:** M2 namespace well-formedness (2026-12-06): enforce the Namespaces-in-XML-1.0 well-formedness constraints so all 14 in-scope `NS1.0` not-wf cases are rejected (QName syntax, reserved xml/xmlns prefixes+URIs, unbound prefixes, 1.1-style unbinding, attribute uniqueness by expanded name, PI-target colon). Namespace processing is gated on a new `namespaceAware` flag (harness sets it from the catalog's `NAMESPACE` attr). Conformance 1425/2312 (not-wf 1326/1326 — all not-wf now pass); 887 expected failures, harness consistent. **M2 is complete:** every non-DTD `not-wf` case is rejected (1326/1326) and there are no non-DTD `valid` cases (all 729 in-scope valid cases use a DOCTYPE, which is M3).
- **Last done:** 2026-12-10: M3 — unified DTD reader is now the DEFAULT and the only DTD path (decision 0012): DTDParser.swift, ExternalSubset.swift, the `unifiedDTD` flag, and the raw DTD-token splice are deleted; the DTD model types moved to DTDModel.swift; the harness runs one path. The reader passes every case the frozen parsers passed: conformance 1995/2001, 6 expected-failures, 243 unit tests, check.sh OK. Element names now accept `%name;` in the external subset ([30] decldecl) and reject it in the internal subset (WFC: PEs in Internal Subset). **M3 COMPLETE.** Steps 6, 7, and 8 done. Canonical output (first and second forms) all matches; `error` cases out of the pass/fail gate (decision 0013); quadratic blow-up test added. Conformance 2001/2001, expected-failures.txt EMPTY, every canonical OUTPUT matches, 244 unit tests, check.sh OK. The M3 Done-when line is met. **M8 COMPLETE — all milestones done.** README guide (7 verified examples), CHANGELOG.md, and tag `v0.1.0` pushed on commit 6a9e7e2 (CI green on both platforms). v0.1.0 is done; a review on 2026-12-11 added M9 (close the gaps, 0.2.0) before the move.

## Needs the Maintainer
- Nothing until M9 is done.

**M7 COMPLETE.** XMLBench parses a generated 50 MB document with the pull, push, and tree APIs; `scripts/check.sh` runs it (skipped under `--quick`); `docs/PERF.md` records the numbers (~47 MB/s pull/push, ~1100 ms, tree adds ~340 MiB). The M7 Done-when line is met.

**M6 COMPLETE.** XMLEncoder/XMLDecoder: structs, optionals, arrays, raw-representable enums, Date, Data round-trip; errors carry the element path. 279 unit tests, conformance 2001/2001, check.sh OK. The M6 Done-when line is met (unit tests cover each supported type and a nested model round-trips).

**M4 COMPLETE; M5 COMPLETE.** M4: all 51 NS1.0 cases pass, well-formedness enforced, resolution exposes (namespace URI, local name). M5: document tree (TreeNode/Document), path queries (child, descendant, attribute, predicate), serializer with indentation/declaration/empty-element/canonical options, and the 10,000-document seeded round-trip property test (parse -> tree -> canonical -> parse -> canonical is stable); canonical OUTPUT is checked by the suite harness against every OUTPUT file via CanonicalWriter. Conformance 2001/2001, 265 unit tests, check.sh OK, CI green. The M5 Done-when line is met. Next: M6 (Codable).
- **Previous:** 2026-12-10: M3 — reference to unparsed entity is not-wf (WFC: Parsed Entity): rejected in resolveNamedEntity and the body-content entity splice; fixes ibm-not-wf-P68-ibm68n08, not-wf-sa-083; 1 new unit test; conformance 1995/2001; 6 expected-failures; check.sh OK.
- **Previous:** 2026-12-10: M3 — element must not have the xmlns prefix (NE13c): the element-prefix check rejects it instead of treating xmlns as always bound; fixes rmt-ns-e1.0-13c; 1 new unit test; conformance 1993/2001; 8 expected-failures; check.sh OK.
- **Previous:** 2026-12-10: M3 — whitespace required after ATTLIST ([53]): the internal-subset parser rejects `<!ATTLISTa` (ibm52n02); the external-subset parser keeps its behaviour because a PE reference may follow the keyword (valid-not-sa-020); 1 new unit test; conformance 1992/2001; 9 expected-failures; check.sh OK.
- **Previous:** 2026-12-10: M3 — colon in entity or notation name is not-wf when namespace-aware (NE08): rejected in both subset parsers, gated on namespaceAware; fixes rmt-ns10-043, rmt-ns10-044; 1 new unit test; conformance 1991/2001; 10 expected-failures; check.sh OK.
- **Previous:** 2026-12-10: M3 — system literals must not contain URI fragments ([11]): '#' rejected in DOCTYPE, ENTITY (SYSTEM/PUBLIC) and NOTATION declarations in both subset parsers; fixes o-p11pass1, uri01; 1 new unit test; conformance 1989/2001; 12 expected-failures; check.sh OK.
- **Previous:** 2026-12-10: M3 — xml:space attribute value must be preserve or default (erratum E57): readStartTag rejects any other value; fixes rmt-e2e-57; 1 new unit test; conformance 1987/2001; 14 expected-failures; check.sh OK.
- **Previous:** 2026-12-10: M3 — reference to an unparsed entity (NDATA) in an entity value is an error (erratum E55): EntityDecl carries isUnparsed; validateInternalSubset rejects the reference; fixes rmt-e2e-55; 1 new unit test; conformance 1986/2001; 15 expected-failures; check.sh OK.
- **Previous:** 2026-12-10: M3 — ATTLIST default required ([60]); S required after SYSTEM/PUBLIC ([75]); nested PE references at the ATTLIST element-name position concatenate (`%e3;`→`doc`, valid-not-sa-023); fixes o-p53fail4, o-p75fail1/2, ibm-not-wf-P53-ibm53n01, ibm-not-wf-P75-ibm75n05, valid-not-sa-023; 3 new unit tests; conformance 1985/2001; 16 expected-failures; check.sh OK.
- **Previous:** 2026-12-08: M3 — content-model validator: parse recursive groups, #PCDATA handling (first atom + all-pipe + zero-or-more), whitespace/space-required, nested-PCDATA rejection, mixed/standard branch checks; 17 stale expected-failures removed; conformance 1695/2002 (valid 564/729, invalid 137/229, error 21/27, not-wf 973/1017); 307 expected-failures; harness OK.
- **Previous:** M3 — undefined entities in internal entity values rejected (CDATA/predefined refs skipped); tests removed: not-wf-sa-077, ibm-not-wf-P66-ibm66n03.xml; 342 expected-failures; conformance 1660/2002. Previous: M3 — PUBLIC/SYSTEM IDs: whitespace required between them, '[' rejected in PUBLIC IDs; 344 expected-failures; conformance 1658/2002. Previous: M3 — DTD validation: circular internal entities rejected, bare '&' in attribute defaults rejected, invalid attribute types rejected, space required between type/default and entity name/value; 349 expected-failures; conformance 1653/2002. M3 — fixed `<!ATTLIST` consume length (9 chars); re-ran full conformance, removed 132 stale expected-failures entries that now pass, added 58 honest M3 DTD-validity expected-failures (unvalidated not-wf cases). Conformance 1583/2312, harness consistent, 729 expected failures.
- **Previous internal-subset fix:** `]`-terminated internal subset now parses; 157 stale entries removed, 101 added. (return at `]`): valid-sa-001 now passes. After the fix, ~258 previously-unparseable DTD cases parse through a now-shallow DTD parser: 157 stale `expected-failures.txt` entries removed, 101 genuine M3-not-validated not-wf cases added (`M3: DTD validity not yet validated`). Conformance total 1489/2312 (valid 144/729, error 23/28, invalid 93/229, not-wf 1229/1326), 823 expected failures, harness consistent.
- **Next step:** M3, "Finishing M3" in `ROADMAP.md` and decision 0012 (replaces 0011): build the one DTD reader (step 2) and entity parsing (step 3) as a rewrite in new files beside the frozen parsers (harness prints both counts), switch to it when it passes every case the old path passes, then canonical output (step 6), steps 7 and 8, and an empty `expected-failures.txt`.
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



## Log

- 2026-12-10: M3 — ATTLIST default required; S after SYSTEM/PUBLIC; nested PE name fragments; 6 cases fixed; 3 unit tests; conformance 1985/2001; 16 expected-failures.
- 2026-12-10: M3 — S required after `<!ENTITY`/`%` ([71]/[72]); 3 cases fixed; 1 unit test; conformance 1979/2001; 22 expected-failures.
- 2026-12-10: M3 — SGML #CURRENT/#CONREF defaults rejected ([60]); 8 cases fixed; 1 unit test; conformance 1976/2001; 25 expected-failures.
- 2026-12-10: M3 — bare `&`/nested refs in attribute-value entity text; external-subset first-declaration binding; 3 cases fixed; 2 unit tests; conformance 1968/2001; 33 expected-failures.
- Older entries: see `docs/LOG.md`.
