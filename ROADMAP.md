# Roadmap

Goal: `swift-xml` 0.1.0, a dependency-free Swift library (5.10+, macOS 13+, iOS 16+, Linux) that parses XML exactly as XML 1.0 (Fifth Edition) and Namespaces in XML 1.0 (Third Edition) define it, as a non-validating processor, with identical behavior on every platform, and writes it back.

Fixed choices: Swift Package Manager only; one library product, `XML`; no dependencies outside the Swift standard library and Foundation, and no use of Foundation's `XMLParser` or `XMLDocument` (they differ between platforms and are a separate module on Linux); MIT license; `scripts/check.sh` runs exactly what CI runs (`ubuntu-latest` and `macos-latest`, free on public repositories). The core is a pull parser (the caller asks for the next event), with a push (callback) API and the tree built on top of it. Safe by default: external entities and external DTD subsets are never fetched, and limits on nesting depth, attribute count, name length, entity expansion size and count (so a "billion laughs" document fails fast), and total size are configurable.

Oracles:
- The W3C XML Conformance Test Suite (www.w3.org/XML/Test/, the `xmlts` release, W3C Software and Document License), vendored under `Tests/Conformance/xmlconf/` with a `SOURCE.md` naming the release and license. For a non-validating processor: every `valid` and `invalid` case must parse (and where an `OUTPUT` canonical form is given, the parser's canonical output must match it byte for byte), and every `not-wf` case must be rejected. Cases that need external entities are run with a test resolver that serves files from the suite only.
- Every numbered production and well-formedness constraint in XML 1.0 and every namespace constraint in Namespaces in XML 1.0, written into tests with the production or constraint name in each test name.
- Round trips: for seeded random documents, parsing the serialized tree gives an equal tree.

## M0: Skeleton and CI
Package `XML`, `scripts/check.sh` (swift build, swift test), `.github/workflows/ci.yml` on `ubuntu-latest` and `macos-latest`, and the vendored suite with its `SOURCE.md`. A test harness that loads every case from the suite's catalog and runs it, and prints the pass count per category. Cases expected to fail for now are listed in `Tests/Conformance/expected-failures.txt`, one case ID and reason per line, never skipped silently; the harness fails if a listed case starts passing, so the list only ever shrinks.
Done when: `scripts/check.sh` passes locally and on CI, and `STATUS.md` records the starting pass counts.

## M1: Characters and the scanner
Encoding detection (byte order marks and the encoding declaration) for UTF-8 and UTF-16, with ISO-8859-1 and US-ASCII; line-end normalization; the `Char`, `Name` and `NameStartChar` productions exactly; comments, processing instructions, CDATA sections, character references, and the XML declaration. Errors carry line, column and byte offset.
Done when: unit tests cover every one of those productions, valid and invalid.

## M2: Elements, attributes and well-formedness
Start, end and empty-element tags, attribute value normalization, the well-formedness constraints (matching tags, unique attributes, no `<` in attribute values, legal characters), and the pull and push event APIs.
Done when: every `not-wf` case in the suite that does not involve a DTD is rejected and every such `valid` case parses.

## M3: DTDs and entities
Internal DTD subsets (element, attribute-list, entity and notation declarations are parsed; content models are kept but not validated), default and fixed attribute values, internal general and parameter entities with every expansion rule, the entity limits from Fixed choices, and external entities through an opt-in resolver that the default configuration never calls.
Done when: every applicable case in the suite passes, every canonical `OUTPUT` matches, `expected-failures.txt` is empty, and a test shows a billion-laughs document failing within the limits.

### How to do M3

`docs/M3-failures.md` lists all 272 failing cases under 14 causes. Most come from two roots: the internal and external subsets have separate declaration parsers, each with its own gaps, and an entity reference in content becomes text instead of being parsed. Fixing one case at a time in two parsers is why progress stalled. Do these steps in order, reading the named sections of XML 1.0 (Fifth Edition) for each. Each step is several commits; commit whenever `scripts/check.sh` passes, and remove the cases that now pass from `expected-failures.txt` each time.

1. **See failures by cause.** `swift run -c release XMLConformance --failures | grep <ID>` prints each failing case with its path and reason. Read the case file and its `.ent` or `.dtd` files before changing code for it.
2. **One DTD reader for both subsets** (fixes D1, D2, D3, D4, D5, D7, D8, and W2; about 224 cases). Replace `DTDParser.swift` and `ExternalSubset.swift` with:
   - `DTDInput.swift`: a stack of inputs. A PE reference pushes its replacement text with one space added before and after (§4.4.8); reaching the end of a pushed text pops it. Inside an entity value, a PE reference pushes the text without the spaces (§4.4.5). An external PE is fetched through the resolver, and its text declaration is read first (§4.3.1).
   - Where a PE reference may appear: in the internal subset only between declarations (WFC: PEs in Internal Subset), but anywhere in the external subset and in external PEs, including inside a declaration, an entity value, or a conditional-section keyword (§2.8, [28a], [31]).
   - One file per declaration, each written from its productions: `ElementDecl.swift` ([45]–[51]), `AttlistDecl.swift` ([52]–[60]), `EntityDecl.swift` ([70]–[76], [9], [66]), and `NotationDecl.swift` ([82], [83], [11]–[13]). Use the same functions for both subsets.
   - `DTDSubset.swift`: the loop over [28b] and [31], including comments, PIs, and (external only) conditional sections, `INCLUDE`, and `IGNORE` ([61]–[65]).
   - Test each production with one passing and one failing case, named after the production, and every W2 case's reason.
3. **Parse entity replacement text** (fixes W1 and D6; 32 cases). Build each internal entity's replacement text at declaration time (§4.5: character and PE references replaced, general references left as they are). On `&name;` in content, push the replacement text onto the scanner's input and parse it as `content` (§4.3.2, §4.4.2). Every element, comment, PI, CDATA section, and reference that starts inside the entity must end inside it. Track the entity depth where each one opens, and throw if it closes at another. External parsed entities come through the resolver, with their text declaration, and follow the same rule. The entity count and expansion-size limits apply here.
4. **Attribute values by §3.3.3** (fixes W4). Normalize recursively: a reference to an internal entity normalizes its replacement text in turn; a `<` from any source is an error (WFC: No < in Attribute Values); an external entity is an error (WFC: No External Entity References). Check WFC: Entity Declared (§4.1) for `standalone="yes"` documents. Apply `ATTLIST` defaults and, for non-`CDATA` types, the extra space normalization.
5. **Namespaces with DTD defaults** (fixes W3). Add defaulted attributes before namespace processing, and reject a colon in entity, notation, and PI names only when `namespaceAware` is true (fixes `ibm05v02` too).
6. **Canonical output.** Write the suite's canonical form (the `OUTPUT` files: James Clark's form, described in `Tests/Conformance/xmlconf/xmltest/canonxml.html`, with the notation form in `sun/cxml.html`) as its own file, and check it in the harness for every case that has `OUTPUT`. List differences in `expected-failures.txt` with the reason `M3: canonical output differs`, and clear them.
7. **Harness scope.** Treat `VERSION="1.1"` cases as out of scope like `XML1.1` ones. For type `error`, XML 1.0 says a processor "may" report the error. Record in a decision whether the harness accepts either outcome for these (and which ones swift-xml detects anyway, such as a fragment in a system ID), and apply it.
8. **Limits.** Add a billion-laughs test that fails within the default limits, and one for a quadratic blow-up (one large entity referenced many times).

**Finishing M3 (added 2026-12-10, after decision 0011 stopped at 1995 of 2001).** Steps 2 and 3 above were never done: the two subset parsers are still separate, and entity replacement text is still spliced in as raw characters, which is why every attempt at the entity expansion regressed other cases. Decision 0012 replaces 0011. Do steps 2 and 3 as written, in new files beside the frozen parsers, switched on by an internal flag; the harness runs both paths and prints both counts, and the old path stays the default meanwhile. When the new path passes every case the old one passes, make it the default and delete `DTDParser.swift`, `ExternalSubset.swift`, and the raw splice in that commit. Then do steps 6, 7, and 8 until `expected-failures.txt` is empty and every canonical `OUTPUT` matches. Never patch the frozen parsers again.

Keep every file under 400 lines as you go: `XMLParser.swift` (773), `Scanner.swift` (522), and `Encoding.swift` (443) are already over, so split each one in the step that touches it.

## M4: Namespaces
Namespace declarations and scoping, prefixed names resolved to (namespace URI, local name), and every namespace constraint.
Done when: every case in the suite's namespace sections passes, and unit tests cover each namespace constraint.

## M5: Tree, queries and serializer
A lightweight value-typed tree (`Document`, `Element`, text, comments, processing instructions), simple path queries (child, descendant, attribute and predicate steps), and a serializer with options for indentation, the XML declaration, empty-element style and canonical XML 1.0 output.
Done when: the round-trip property holds for 10,000 seeded random documents, canonical output matches the suite's `OUTPUT` files, and tests cover each query step.

## M6: Codable
`XMLEncoder` and `XMLDecoder`: structs, enums, optionals, arrays and dictionaries, with options for what maps to attributes versus child elements, text content, `Date` and `Data` strategies, and errors that give the element path.
Done when: unit tests cover each supported type and option and each error, and a nested model round-trips.

## M7: Performance
A benchmark (parse a 50 MB generated document with the pull API, the push API and the tree; record the times and peak memory in `docs/PERF.md`) with a quick mode in `scripts/check.sh`.
Done when: the benchmark runs in `scripts/check.sh` and `docs/PERF.md` records the numbers.

## M8: Documentation and 0.1.0
README API guide with examples verified against the real API by a test, `CHANGELOG.md`, and tag `v0.1.0`.
Done when: the tag is pushed on a commit whose CI is green on both platforms. Then list "Move to BITS-Freeware" under Needs the Maintainer.

## M9: Close the gaps, 0.2.0

A review of v0.1.0 (2026-12-11) found the conformance work sound: `expected-failures.txt` is empty, every canonical `OUTPUT` matches, and the billion-laughs test passes. It also found gaps against this roadmap and the README:

- M6 promised dictionaries, attribute-versus-element options, a text-content option, and `Date` and `Data` strategies, with tests for each option. `XMLEncoder` and `XMLDecoder` have no options, no dictionary support, and 14 tests.
- The README calls the parser streaming, but it takes the whole document as one `[UInt8]`. `docs/PERF.md` shows about 445 MiB peak for a 50 MB document on the pull API.
- The shipped `XML` library carries test-only code: the conformance harness, the catalog reader, `MiniXML`, and a leftover `Placeholder.swift` with a public `enum XML`.
- `XMLParser.swift` has 1,273 lines and `Scanner.swift` has 629, against the 400-line rule in `AGENTS.md`.
- `STATUS.md` contradicts itself: the header says "M3 starting" while the body says every milestone is done.

Do these steps in order. Each step is one or more green commits.

1. **Codable, as M6 promised.** Each option gets a test, and each error gets a test.
   - Add `XMLEncoder` and `XMLDecoder` options: a per-key node strategy that maps a key to an attribute or a child element; a text-content key for an element's character data; `dateEncodingStrategy` and `dateDecodingStrategy` (ISO 8601, seconds since 1970, a custom closure); and `dataEncodingStrategy` and `dataDecodingStrategy` (base64, custom).
   - Add `[String: T]` dictionaries, encoded as one element per entry, with a key-ordering choice so output is deterministic.
   - Add tests for each option and each error.
   - Add a nested model that round-trips with attributes, text content, a dictionary, dates, and data together.
   - Record the design in a decision.
2. **Incremental input.** The parser reads bytes in chunks, so memory follows nesting depth and the largest single token, not document size.
   - Add a byte-source protocol with implementations for `[UInt8]`, `Data`, and a file read in 64 KiB chunks.
   - Add a push-style `feed(_:)` and `finish()` that can stop mid-token and resume.
   - Keep `init(bytes:)` as a convenience over the new source.
   - The conformance harness runs every case three ways: as one buffer, fed in 1-byte chunks, and fed in 7-byte chunks. All three must give identical events and outcomes.
   - Add a unit test that splits every suite document at every byte position up to 2 KB, and gets the same events as the whole-buffer parse.
   - Record the design in a decision.
3. **Prove the memory.** `XMLBench` writes its 50 MB document to a temporary file first, then measures the pull and push APIs reading from that file through the chunked source.
   - Record peak RSS above the baseline in `docs/PERF.md`.
   - It must stay under 32 MiB for pull and push.
   - Add a scaling check that 4 times the input takes less than 8 times the time.
   - Measure in a release build.
4. **A clean library.**
   - Move `ConformanceHarness.swift`, `ConformanceCatalog.swift`, and `MiniXML.swift` into a non-product target, `XMLConformanceKit`. The tests and the `XMLConformance` executable use it.
   - Delete `Placeholder.swift`.
   - Nothing in the `XML` product's public API exists only for tests.
5. **Files under 400 lines.** Split `XMLParser.swift` and `Scanner.swift` by concern, for example tags, attributes, references, the DTD hand-off, and the prolog. Behavior stays the same: conformance, unit tests, and canonical output must be identical before and after.
6. **Status and release.**
   - Rewrite `STATUS.md` under 60 lines, and move older log lines to `docs/LOG.md`.
   - Update the README: the incremental API, the Codable options, and accurate wording about memory. Verify every example by a test.
   - Add a `CHANGELOG.md` entry for 0.2.0.
   - Tag `v0.2.0` on a commit whose CI is green on both platforms.

Done when: every M6 option and dictionaries are implemented and tested; conformance passes all three ways with `expected-failures.txt` still empty; the byte-split test passes; `docs/PERF.md` shows pull and push under 32 MiB above baseline from a file; the `XML` product has no test-only public API; every source file is under 400 lines; and `v0.2.0` is tagged on green CI. Then list "Move to BITS-Freeware" under Needs the Maintainer.
