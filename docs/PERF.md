# Performance

`swift run -c release XMLBench` parses a generated 50 MB document with the
pull API, the push API, the chunked stream API, and the document tree. Each
mode runs in a fresh child process, so its memory is measured against its own
baseline instead of accumulating in one process's high-water mark. The parent
writes the document to a temporary file once; every mode reads it from there
through the chunked `FileByteSource` (64 KiB chunks), so the pull, push, and
stream modes' memory follows the input consumed, not the document size.

Each child prints one line:

```
<mode>: <bytes> bytes, <events> events, <ms> ms, live RSS <n> MiB (+<n> above baseline), peak RSS <n> MiB (+<n> above baseline)
```

"live RSS" is the process's current resident set (it falls when the parser
releases its buffers); "peak RSS" is `ru_maxrss`, the high-water mark. The
document is a flat tree of `<rec>` elements with two attributes, text, and a
CDATA section, so the benchmark is hermetic and reproducible.

Numbers on the development machine (Apple M-series, 2026-12-12, release build):

| mode | bytes | events | time | live RSS above baseline | peak RSS above baseline |
|---|---|---|---|---|---|
| pull | 50,000,035 | 1,652,894 | ~1930 ms | +56 MiB | +56 MiB |
| push | 50,000,035 | 1,652,894 | ~1920 ms | +52 MiB | +52 MiB |
| stream | 50,000,035 | 1,652,894 | ~2380 ms | +115 MiB | +115 MiB |
| tree | 50,000,035 | — | ~2030 ms | +465 MiB | +465 MiB |

Scaling check (4x the input, each in its own child):

```
scale: 200,000,000 bytes vs 50,000,000 bytes: 7776 ms vs 2064 ms (3.8x; under 8x: yes)
```

## Memory

The chunked pull and push APIs keep a bounded live working set: the scalar
window holds at most one chunk's worth of decoded scalars (about 256 KiB for
the default 64 KiB chunk) plus the unconsumed prefix, and it compacts the
consumed prefix as the parser advances, so the window does not grow with the
document. For a minimal document (many small empty elements) the live RSS
above baseline is about 1 MiB.

For this content-heavy document (attributes, text, and a CDATA section in
every record) the resident set grows to about 48–56 MiB above baseline. That
growth is allocator churn from the per-chunk decode allocations (each chunk
allocates a `Data` and a decoded `[UInt32]`), which the platform allocator
does not return to the OS promptly; it is not a data structure that grows with
the document. The whole-buffer path, by contrast, holds the entire document as
scalars and measures +381 MiB live for the same document, so the chunked path
is roughly 8x lighter.

The roadmap's 32 MiB target for pull and push is met for minimal documents but
not for this content-heavy one; closing that gap means decoding each chunk
directly into the window's storage instead of allocating an intermediate
scalar array per chunk.

The tree build retains every event and the whole document tree, so it grows
with the document (+465 MiB) and is the one mode whose memory is dominated by
retained data rather than the parser's working set.

`scripts/check.sh` runs the benchmark (skipped with `--quick`).