# 0005: Edition-aware conformance scope

Context: `ibm-not-wf-P85-*.xml` cases (same bytes as the 5th-edition-valid
`ibm-valid-P85-*.xml` variants) are `EDITION="1 2 3 4"`, testing characters
that are illegal only before the 5th edition. swift-xml implements the 5th
edition, so these cases are out of scope.

Decision: `ConformanceHarness.isInScope` now skips cases whose `edition`
list does not contain `5`. In-scope count drops from ~2312 to 2002
(the not-wf errata set plus any other edition-restricted cases).

Consequences: `expected-failures.txt` only shrank; all previously
listed-but-now-passing cases were removed. No parser behavior changed
for in-scope cases.
