# Status

- **Current milestone:** M3 (DTDs, entities and validity) — starting.
- **M2 done:** M2 namespace well-formedness (2026-12-06): enforce the Namespaces-in-XML-1.0 well-formedness constraints so all 14 in-scope `NS1.0` not-wf cases are rejected (QName syntax, reserved xml/xmlns prefixes+URIs, unbound prefixes, 1.1-style unbinding, attribute uniqueness by expanded name, PI-target colon). Namespace processing is gated on a new `namespaceAware` flag (harness sets it from the catalog's `NAMESPACE` attr). Conformance 1425/2312 (not-wf 1326/1326 — all not-wf now pass); 887 expected failures, harness consistent. **M2 is complete:** every non-DTD `not-wf` case is rejected (1326/1326) and there are no non-DTD `valid` cases (all 729 in-scope valid cases use a DOCTYPE, which is M3).
- **Last done:** 2026-12-10: M3 — PubidChar validation + NOTATION PUBLIC ID rules: PubidLiteral content now validated against production [12] `PubidChar` (rejects `"`, `\`, `<`, `>`, `&`, entity refs, tab, and other non-PubidChar); NOTATION declarations require whitespace between `PUBLIC` and the PubidLiteral ([85] `PublicID ::= 'PUBLIC' S PubidLiteral`); NDataDecl restricted to external entities only (SYSTEM/PUBLIC), rejected after replacement-text entities ([70]). Fixes 17 valid cases (p12pass1, p73pass1, notation01, attr02/03/04/11/12, pubid01/02/04, valid-sa-069/090, o-p12pass1, o-p29pass1, o-p76pass1, ibm-valid-P56-ibm56v08, ibm-valid-P82-ibm82v01) and 7 not-wf cases (p12fail1-7, ibm83n04, o-p73fail3); no valid regressions; 7 new unit tests; conformance 1899/2002 (valid 683/729, invalid 218/229, error 20/27, not-wf 978/1017); 103 expected-failures; check.sh OK.
- **Last done:** 2026-12-10: M3 — NDATA clause + NOTATION declaration well-formedness: external `<!ENTITY ... SYSTEM/PUBLIC ... NDATA name>` now parses (whitespace required before and after NDATA); `<!NOTATION name SYSTEM/PUBLIC ...>` now requires whitespace after the keyword and between the name and the ID, and a SYSTEM or PUBLIC ID is mandatory. Fixes 15 "expected > in ENTITY declaration" cases (6 valid + 9 invalid) and 4 not-wf cases (ibm76n03, ibm82n01/03, sa-069); no valid regressions; 6 new unit tests; conformance 1882/2002 (valid 674/729, invalid 213/229, error 20/27, not-wf 975/1017); 120 expected-failures; check.sh OK.
- **Last done:** 2026-12-09: M3 — conditional-section-name parameter-entity expansion: the section name after `<![` may be a PE reference, expanded using the internal subset's PE values (`initialDTD`), and the result must be `INCLUDE`/`IGNORE` (a non-keyword is not-wf). This fixes cond01/cond02 (internal redeclares `%MAYBE;` to `CDATA`/empty → not-wf) while keeping valid-not-sa-014/015/016 (internal `%e;` = `INCLUDE`/`IGNORE` → valid). 41 stale expected-failures removed (20 + 21 across two runs); conformance 1789/2002 (valid 628/729, invalid 167/229, error 21/27, not-wf 973/1017); 213 expected-failures; check.sh OK.
- **Last done:** 2026-12-08: M3 — external general entity splicing: parsed external entities are fetched via the configured resolver, decoded (BOM + optional text declaration per §4.3.3) and parsed in place, with a recursion guard (No Recursion WFC). Text declarations now validated: `standalone` rejected and version must match the document's (not-wf-ext-sa-002, rmt-e2e-38 now rejected); 18 stale expected-failures removed; conformance 1748/2002 (valid 607/729, invalid 147/229, error 21/27, not-wf 973/1017); 254 expected-failures; check.sh OK.
- **Last done:** 2026-12-08: M3 — parameter-entity expansion in external-subset sections, internal-subset parameter-entity expansion, optional version attribute in external text declarations, whitespace required after PUBLIC; 28 stale expected-failures removed; conformance 1730/2002 (valid 595/729, invalid 141/229, error 21/27, not-wf 973/1017); 272 expected-failures; check.sh OK.
- **Last done:** 2026-12-08: M3 — parameter-entity DTD parsing: space required before '%' (not-wf-sa-165/175, o-p72fail1 rejected), internal entity VALUES rejecting illegal chars (FFFF); attribute-default values now expand parameter entity references (not blanket '&' rejection); stale expected-failures removed; conformance 1702/2002 (valid 570/729, invalid 138/229, error 21/27, not-wf 973/1017); 300 expected-failures; harness OK.
- **Previous:** 2026-12-08: M3 — content-model validator: parse recursive groups, #PCDATA handling (first atom + all-pipe + zero-or-more), whitespace/space-required, nested-PCDATA rejection, mixed/standard branch checks; 17 stale expected-failures removed; conformance 1695/2002 (valid 564/729, invalid 137/229, error 21/27, not-wf 973/1017); 307 expected-failures; harness OK.
- **Previous:** M3 — undefined entities in internal entity values rejected (CDATA/predefined refs skipped); tests removed: not-wf-sa-077, ibm-not-wf-P66-ibm66n03.xml; 342 expected-failures; conformance 1660/2002. Previous: M3 — PUBLIC/SYSTEM IDs: whitespace required between them, '[' rejected in PUBLIC IDs; 344 expected-failures; conformance 1658/2002. Previous: M3 — DTD validation: circular internal entities rejected, bare '&' in attribute defaults rejected, invalid attribute types rejected, space required between type/default and entity name/value; 349 expected-failures; conformance 1653/2002. M3 — fixed `<!ATTLIST` consume length (9 chars); re-ran full conformance, removed 132 stale expected-failures entries that now pass, added 58 honest M3 DTD-validity expected-failures (unvalidated not-wf cases). Conformance 1583/2312, harness consistent, 729 expected failures.
- **Previous internal-subset fix:** `]`-terminated internal subset now parses; 157 stale entries removed, 101 added. (return at `]`): valid-sa-001 now passes. After the fix, ~258 previously-unparseable DTD cases parse through a now-shallow DTD parser: 157 stale `expected-failures.txt` entries removed, 101 genuine M3-not-validated not-wf cases added (`M3: DTD validity not yet validated`). Conformance total 1489/2312 (valid 144/729, error 23/28, invalid 93/229, not-wf 1229/1326), 823 expected failures, harness consistent.
- **Next step:** M3 — continue DTD validity: 129 expected-failures remain. Top valid-rejected causes (parser too strict): "expected > in ENTITY declaration" (15), "entity value must not contain %" (14), "whitespace required between public and system IDs" (12), "whitespace before content-model operator" (11). Top not-wf-still-parsing: 46 unvalidated cases. Known gap: DOCTYPE with the external-subset identifier *after* the internal subset (`<!DOCTYPE r [ ... ] SYSTEM "x">`) is rejected; supported order is identifier-first.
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

- **Last done:** M3 attempt reverted — internal entity values containing markup (e.g. `<foo>`, `<e/>`) are valid per 4.3.2; not-wf-sa-090/092/103 and valid-sa-024/053/086/087/140/141 all kept. Decision: docs/decisions/0008-entity-value-markup.md. Previous: M3 — undefined entities in internal entity values rejected (CDATA/predefined refs skipped); 2 stale entries removed; conformance 1660/2002.

- **Last done:** M3 content-model validation — rejected operator-after-operator (e.g. `(doc*?)`); conformance 1661/2002 (341 expected-failures); not-wf-sa-138 removed. Previous: M3 attempt reverted — internal entity values may contain markup; decision 0008.

## Needs the Maintainer

- Nothing yet.

## Log

- 2026-12-10: M3 — PubidChar validation + NOTATION PUBLIC ID rules: PubidLiteral content validated against [12] PubidChar; NOTATION requires whitespace between PUBLIC and PubidLiteral; NDataDecl restricted to external entities; 17 valid + 7 not-wf cases fixed; 7 unit tests; conformance 1899/2002; 103 expected-failures.
- 2026-12-10: M3 — NDATA clause + NOTATION declaration well-formedness: `NDATA name` on external entities parses (whitespace required before/after NDATA); NOTATION decl requires whitespace after keyword and between name and ID, and a mandatory SYSTEM/PUBLIC ID; 19 cases fixed, no valid regressions; 6 unit tests; conformance 1882/2002; 120 expected-failures.
- 2026-12-10: M3 — ATTLIST enumerated/NOTATION types: `(a|b|c)` and `NOTATION (n|m)` parse (commas/empty rejected), whitespace required between attr name and type and after `NOTATION`; 33 cases fixed, no valid regressions; 5 unit tests; conformance 1873/2002; 129 expected-failures.
- 2026-12-10: M3 — No External Entity References WFC (standalone): capture `standalone` from XML decl, track external-subset entity names, reject references under `standalone="yes"`; 51 stale expected-failures removed; conformance 1840/2002; decision 0009.
- Older entries: see `docs/LOG.md`.
