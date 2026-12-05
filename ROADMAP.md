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
