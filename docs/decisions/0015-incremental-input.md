# 0015: Incremental input (M9 step 2)

## Context

Roadmap M9 found that the README calls the parser streaming but it took the
whole document as one `[UInt8]`, and `docs/PERF.md` showed about 445 MiB peak
for a 50 MB document on the pull API. The parser must read bytes in chunks so
memory follows the input consumed, not the document size, and the conformance
suite must pass when the document is fed in pieces.

## Decision

- A shared, refillable scalar window (`InputWindow`) is the parser's only
  input. The scanner's read position is a view of the window's position, and
  the DTD reader's bottom frame reads the document's own text through the
  same window, so neither copies the document.
- `ByteSource` is the chunk protocol, with `ArrayByteSource`,
  `DataByteSource`, `FileByteSource` (64 KiB chunks), and `ChunkQueueSource`
  (the `feed`/`finish` queue). `XMLStreamParser` wraps an `XMLParser` over a
  `ChunkQueueSource` and exposes `feed(_:)`, `finish()`, `next()`,
  `isPaused`, and `isFinished`.
- The window refills on demand inside the scanner's non-throwing
  `peek`/`peekAt`/`matches`/`atEnd`; a refill error is recorded and rethrown
  by the next `throws` call (`checkRefillError`), which `next()` and the
  unexpected-EOF throws check first. The window compacts the consumed prefix
  as the parser advances and normalizes line endings across chunk boundaries
  (a held-back CR so a split CRLF pair is one LF).
- A chunk boundary can split a multi-byte character. `Encoding.decodeRawPrefix`
  decodes whole characters and reports how many bytes it consumed; the window
  holds back the incomplete trailing sequence (`rawPartial`) and prepends it
  to the next chunk. UTF-16 endianness is fixed by the BOM once and kept in
  the window.
- Encoding detection collects bytes until the declaration's `encoding` value
  is complete (`Encoding.encodingDeclarationComplete`), so a
  BOM-versus-declaration mismatch is not missed when the detection prefix
  ends inside the declaration; the declared-name scan treats a truncated tail
  as "not readable yet" rather than a (wrong) complete name.
- The conformance harness runs every case three ways — whole buffer, 1-byte
  chunks, 7-byte chunks — and requires identical events and outcomes. The
  byte-split test splits suite documents at sampled positions (and a
  multi-byte/CRLF/UTF-16 document at every position) and compares to the
  whole-buffer parse.

## Consequences

- `init(bytes:)` stays a convenience over the window (a whole-buffer window),
  so the existing API and all whole-buffer behaviour are unchanged.
- Memory follows the input consumed: the window holds at most the unconsumed
  prefix plus one chunk's worth of decoded scalars, plus any held-back
  partial character. The benchmark (M9 step 3) measures this.
- A pause happens whenever the window runs dry, which is always at a token
  boundary; `feed`/`finish` resume exactly where the parser stopped. A
  rejected document is rejected for its real cause (the deferred refill error
  surfaces before the end-of-input error).
- The three-way conformance run triples the harness's parse work; it is still
  well under a minute in a release build.