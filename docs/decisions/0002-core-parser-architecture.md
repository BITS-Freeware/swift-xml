# 0002 — Core parser architecture

## Context

The library is a pull parser (the caller asks for the next event), with a push
(callback) API and the tree built on top. It must behave identically on every
platform, so it uses only the Swift standard library and the Foundation APIs
that exist on Linux (no CoreFoundation, no `XMLParser`/`XMLDocument`). Errors
must carry line, column and byte offset. The scanner (M1) feeds the parser
(M2), which feeds the tree (M5).

## Decision

- **Encoding layer** (`Encoding`): detects the encoding from the byte-order
  mark and the `encoding` declaration, then decodes the byte stream into an
  array of Unicode scalar values (`[UInt32]`). Supported: UTF-8, UTF-16 (BE
  and LE), US-ASCII, ISO-8859-1. Line endings (`\r\n`, `\r`, `\n`) are
  normalized to `\n` during decoding. The byte width of each scalar is
  recomputed from the encoding and the scalar value (no per-scalar storage),
  so the scanner can track the original byte offset incrementally.
- **Scanner** (`Scanner`): operates on the decoded scalar array. It is a
  forward-only pull scanner that maintains `index` (scalar position), `line`,
  `column` and `byteOffset` incrementally. It exposes low-level primitives
  (`peek`, `advance`, `skipWhitespace`) and higher-level scans for each M1
  production (comment, PI, CDATA, character reference, XML declaration).
- **Productions** (`Productions`): the `Char`, `Name`, `NameStartChar`
  character classes exactly as XML 1.0 defines them, as pure functions over a
  scalar value.
- **Errors** (`XMLParserError`): every error carries the line, column and byte
  offset where it was detected, plus a stable case for programmatic handling.
- The pull parser's event stream and the push/tree layers are built in M2 and
  M5 on top of the scanner; M1 only delivers the scanner and its unit tests.

## Consequences

- Decoding the whole document up front makes random access and byte-offset
  tracking simple at the cost of holding the decoded scalars in memory; this
  is acceptable for the target sizes and is measured in M7.
- Keeping the scanner forward-only and stateful means the parser must drive it
  in order; backtracking is limited to within a single token.
- The scanner is internal to the `XML` module; the public surface is the event
  API introduced in M2.
