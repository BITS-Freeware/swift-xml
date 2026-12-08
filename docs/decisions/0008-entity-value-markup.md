# 0008 — Internal entity values may contain markup

## Context
M3 tried to reject internal entity values containing literal `<` (like `<foo a='&#38;'>`) at DTD parse time. This false-positived on valid-sa-024 (`"&#60;foo></foo>"`), valid-sa-053 (`"<e/>"`), valid-sa-086/087, invalid-sa-140/141 and similar — all of which are valid per the spec.

## Decision
Internal entity values may contain markup (`<foo>`); the parser does NOT reject literal `<`. Only `&` (bare, not a valid reference) and `%` (bare, not a valid parameter-entity ref) are rejected at parse time, and `]]>` markers in CDATA sections are skipped.

## Consequences
- not-wf-sa-090/092/103/115, valid-sa-069/094/097 and similar cases stay in expected-failures.txt (M3: DTD validity not yet validated).
- The remaining not-wf cases need element content-model validation + entity-content expansion, which is a larger M3 sub-milestone.
