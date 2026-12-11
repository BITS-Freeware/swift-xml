# Performance

`swift run -c release XMLBench` parses a generated 50 MB document with the
pull API, the push API, and the document tree, and prints one line per mode:

```
<pull>: <bytes> bytes, <events> events, <ms> ms, peak RSS <n> MiB (baseline <n> MiB)
```

The document is generated in memory (a wide, flat tree of `<rec>` elements
with two attributes, text, and a CDATA section) so the benchmark is hermetic
and reproducible. Peak RSS is the process's `ru_maxrss` from `getrusage`;
"baseline" is the RSS before the measured run.

Numbers on the development machine (Apple M-series, 2026-12-11):

| mode | bytes | events | time | peak RSS |
|---|---|---|---|---|
| pull | 50,000,072 | 1,785,717 | ~1030 ms | ~445 MiB |
| push | 50,000,072 | 1,785,717 | ~1060 ms | ~446 MiB |
| tree | 50,000,072 | — | ~1100 ms | ~788 MiB |

The pull and push APIs parse at roughly 47 MB/s with a constant memory
footprint (~445 MiB, dominated by the in-memory 50 MB document plus the
scanner's working set). The tree build adds the document tree on top, about
340 MiB more, and is a little slower because it retains every event.

`scripts/check.sh` runs the benchmark (skipped with `--quick`).