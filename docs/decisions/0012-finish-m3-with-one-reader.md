# 0012 — Finish M3 by building the one DTD reader and entity parsing beside the old code

Supersedes 0011.

## Context

Decision 0011 froze the parser at 1995 of 2001 cases with 6 expected failures and deferred canonical output and entity expansion "to a focused effort". That leaves M3's "Done when" line unmet: `expected-failures.txt` is not empty, and no canonical `OUTPUT` is checked. M3 is not done, and the roadmap has no place for deferring part of a milestone.

The four reverted attempts all patched the existing code, which still has two separate declaration parsers (`DTDParser.swift`, 1294 lines, and `ExternalSubset.swift`, 1013 lines) and splices entity replacement text into the input as raw characters. That is the cause the "How to do M3" steps 2 and 3 name, and why each patch regressed other cases: a fix in one parser's entity path is not seen by the other, and a raw splice re-scans replacement text that §4.4 and §4.5 say must not be re-scanned. Steps 2 and 3 were skipped; the fix is to do them as written, not to patch again.

## Decision

- Do "How to do M3" steps 2 and 3 as a rewrite in new files on `main`, beside the frozen parsers and switched on by an internal flag, not as patches to the frozen code:
  - Step 2: `DTDInput.swift` (the input stack), one file per declaration, and `DTDSubset.swift`, used by both subsets. Delete `DTDParser.swift` and `ExternalSubset.swift` when the new reader replaces them.
  - Step 3: replacement text built at declaration time (§4.5), and a general entity reference in content pushes that text onto the scanner's input and parses it as `content`, never as raw characters spliced into the document.
- The conformance harness runs both paths and prints both counts. The default stays on the old path, so the main count and `expected-failures.txt` never regress, and the new path's count is printed and recorded in `STATUS.md` on every push.
- When the new path passes every case the old one passes, make it the default and delete `DTDParser.swift`, `ExternalSubset.swift`, and the raw splice in the same commit.
- Then do steps 6 (canonical output), 7, and 8, clearing `expected-failures.txt`.
- Every new file stays under 400 lines.

## Consequences

- M3 ends only when its "Done when" line holds: every applicable case passes, every canonical `OUTPUT` matches, and `expected-failures.txt` is empty.
- The new path may pass fewer cases than the old one for a while. That is expected, and it is why the old path stays the default until the switch.
- The six remaining expected failures are fixed on the new reader, not on the frozen code.
