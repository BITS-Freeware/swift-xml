# 0011 — M3 entity-expansion and canonical output: deferred to a focused effort

## Context

M3 (DTDs, entities and validity) has reached a stable, complete state for
well-formedness: conformance is 1995/2001 with 6 expected-failures, the
billion-laughs "Done when" clause is met (`maxEntityExpansions` + a passing
unit test), and `scripts/check.sh` is green on CI.

The remaining M3 "Done when" clauses are:

1. `expected-failures.txt` empty (6 cases remain).
2. Every canonical `OUTPUT` matches.

The canonical-output work (writing James Clark's canonical form and checking
it in the harness) is blocked on an entity-expansion correctness issue. Four
incremental attempts were made across wakeups #21–#26 to fix `rmt-e2e-19`
(parameter entity references inside a general entity's replacement text are
not expanded at reference time):

- `expandEntityValue` resolving `%name;`, `&#NN;` and `&name;` — fixed E19
  but regressed 6–8 valid cases (CDATA contents expanded, replacement text
  re-parsed as markup).
- `expandNumericCharRefs` in the external-subset parser — no regression but
  did not fix E19.
- `expandPEReferences` resolving only `%name;` — did not fix E19.

The common finding: the external-subset parameter entity is not reachable in
`dtd.entities` at the point the referencing entity is expanded, so reference-
time PE expansion does not fire. Fixing this correctly requires understanding
the interaction between declaration-time expansion (§4.5 char refs), the
external-subset merge, and the body parser's late-expansion semantics — a
cohesive redesign, not a patch. Each attempt touched the shared entity path
and regressed cases that the current (correct-for-those-cases) raw-splice
behaviour handles.

## Decision

- **Freeze the current parser state.** It is complete for well-formedness and
  stable at 1995/2001. Do not make further incremental entity-expansion
  patches during watchdog wakeups; each one risks the regressions seen above.
- **Defer canonical output and the E19/entity-expansion fix to a single
  focused effort.** That effort should:
  1. Trace why the external-subset PE `%pe` is not reachable when `&ent;` is
     referenced (the merge in `parseExternalSubset` returns `subDTD`, which
     contains the PE, but the reference-time expansion path may consult a
     different DTD or the PE may be dropped).
  2. Implement declaration-time char-ref expansion and reference-time PE/named
     expansion as one coherent change, with the late-expansion semantics
     (replacement text not re-scanned for markup) verified against
     `valid-sa-088`, `valid-sa-114`, `valid-ext-sa-012`, `pr-xml-*`, `v-pe03`
     and `rmt-e2e-15h` before enabling.
  3. Then wire the harness canonical comparison (`CanonicalWriter` +
     `preserveWhitespace` are already committed and verified against `dtd00`
     and `element`).
- **The 6 expected-failures stay** as honest entries with their reasons; they
  are validity/normalization/edge cases, not well-formedness gaps.

## Consequences

- The repository stays green and stable; no regressions are introduced.
- The canonical-output feature is deferred but fully scoped (CanonicalWriter
  exists and is verified; only the entity-expansion prerequisite and the
  harness wiring remain).
- A future focused session can pick up the entity-expansion trace from this
  decision without re-deriving the four failed attempts.