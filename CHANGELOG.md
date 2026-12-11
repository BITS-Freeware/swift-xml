# Changelog

## v0.2.1

- **Lower memory for file input.** `FileByteSource` maps the file read-only and hands out slices of the mapping, instead of allocating a fresh `Data` for every 64 KiB chunk. The allocator was slow to return those pages, so a long parse's resident set grew by about 1 MiB per chunk. Pull and push parsing of a 50 MB file now stay about 5 MiB above baseline. Platforms where mapping isn't safe fall back to chunked reads. See `docs/PERF.md`.
- The README installs from BITS-Freeware/swift-xml.

## v0.2.0

Closing the gaps a review of v0.1.0 found (ROADMAP.md M9):

- **Incremental input.** The parser reads bytes in chunks through a shared,
  refillable scalar window, so memory follows the input consumed, not the
  document size. A `ByteSource` protocol with in-memory, `Data`, file (64 KiB
  chunks), and feed/finish-queue implementations; `XMLStreamParser` with
  `feed(_:)`, `finish()`, `next()`, `isPaused`, and `isFinished`. A token
  reader that runs out of input mid-token pauses and rewinds instead of
  erroring, so a feed boundary can split any token. The conformance suite is
  run three ways — whole buffer, 1-byte chunks, and 7-byte chunks — and all
  three must give identical events and outcomes; a byte-split test splits
  suite documents and compares to the whole-buffer parse. (Decision 0015.)
- **Codable options and dictionaries.** `XMLEncoder`/`XMLDecoder` options: a
  per-key attribute-versus-element node strategy, a text-content key, Date
  strategies (seconds and milliseconds since 1970, ISO 8601, custom), and
  Data strategies (base64, custom). `[String: T]` dictionaries encode as one
  child element per entry with a key-order choice (sorted by default, so
  output is deterministic). (Decision 0014.)
- **Benchmark.** `XMLBench` writes its 50 MB document to a temporary file and
  runs each mode in a fresh child process, measuring live and peak RSS above
  baseline; a 4x scaling check. See `docs/PERF.md`.
- **Clean library.** The test-only conformance harness, catalog reader, and
  minimal XML reader moved to a non-product `XMLConformanceKit` target; the
  `Placeholder.swift` skeleton is deleted. The shipped `XML` library carries
  no test-only code.
- **File sizes.** `XMLParser.swift`, `Scanner.swift`, `Encoding.swift`,
  `DTDReader.swift`, and `XMLInput.swift` split by concern into extension
  files; every source file is under 400 lines, with identical behavior.

Conformance: 2001/2001 cases, `expected-failures.txt` empty. 308 unit tests.

## v0.1.0

The first release: a pure-Swift, streaming XML 1.0 and Namespaces parser
held to the W3C XML Conformance Test Suite (2001 cases, all passing), with:

- A pull parser (`XMLParser.next()`), a push parser (`XMLParser.parse(_:)`),
  and a value-typed document tree (`Document`, `TreeNode`).
- Namespace well-formedness enforcement and resolution to (namespace URI,
  local name) on names and attributes.
- DTD support: internal and external subsets through one reader, element,
  attribute-list, entity, and notation declarations, content models (kept,
  not validated), default and fixed attribute values, and internal general
  and parameter entities with the expansion rules of §4.4 and §4.5.
- Entity replacement text parsed as content (not spliced raw), with the
  entity limits of the Fixed choices so a billion-laughs document fails fast.
- External entities through an opt-in resolver; the default configuration
  never fetches one.
- A serializer with options for indentation, the XML declaration,
  empty-element style, and canonical XML 1.0 output.
- `Codable` support (`XMLEncoder`, `XMLDecoder`): structs, enums,
  optionals, arrays, `Date` and `Data`, with errors carrying the element
  path.
- A benchmark (`XMLBench`) parsing a generated 50 MB document with the pull,
  push, and tree APIs; see `docs/PERF.md`.

No dependencies outside the Swift standard library and Foundation. Works on
macOS, iOS and Linux.