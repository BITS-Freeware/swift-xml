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
| pull | 50,000,035 | 1,652,894 | ~1880 ms | +4 MiB | +4 MiB |
| push | 50,000,035 | 1,652,894 | ~1920 ms | +5 MiB | +5 MiB |
| stream | 50,000,035 | 1,652,894 | ~1920 ms | +64 MiB | +64 MiB |
| tree | 50,000,035 | — | ~2030 ms | +430 MiB | +430 MiB |

Scaling check (4x the input, each in its own child):

```
scale: 200,000,000 bytes vs 50,000,000 bytes: 7595 ms vs 1901 ms (4.0x; under 8x: yes)
```

## Memory

The chunked pull and push APIs keep a bounded live working set: the scalar
window holds at most one chunk's worth of decoded scalars (about 256 KiB for
the default 64 KiB chunk) plus the unconsumed prefix, and it compacts the
consumed prefix as the parser advances, so the window does not grow with the
document. Pull and push measure +4–5 MiB above baseline for this 50 MB
document — under the 32 MiB target.

Getting there mattered: `FileByteSource` first read the file with
`FileHandle.readData`, which allocates a fresh `Data` per 64 KiB chunk. The
platform allocator does not return those pages promptly, so a long parse's
resident set grew about 1 MiB per chunk (~48 MiB for 50 MB) even though the
parser's live working set was bounded — churn, not retained data. `FileByteSource`
now maps the file read-only (`Data(contentsOf:.mappedIfSafe)`) and hands out
slices of the mapping, so the only per-chunk heap allocation is the `[UInt8]`
copy the source returns, and pull/push drop to +4–5 MiB. Platforms where
mapping is not safe fall back to `readData`.

The stream mode's +64 MiB is a benchmark artifact, not the streaming API's:
the bench feeds the whole file into the `ChunkQueueSource` before draining, so
the queue holds the document. Feeding and draining in lockstep (the streaming
API's intended use) keeps the resident set flat — about +1 MiB.

The tree build retains every event and the whole document tree, so it grows
with the document (+430 MiB) and is the one mode whose memory is dominated by
retained data rather than the parser's working set. The whole-buffer pull path,
by contrast, holds the entire document as scalars and measures +381 MiB live
for the same document, so the chunked path is roughly 8x lighter.

`scripts/check.sh` runs the benchmark (skipped with `--quick`).