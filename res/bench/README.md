# Claret benchmarks

These paired microbenchmarks launch `_build/claret` and the unmodified Janet
1.41.2 executable at `_build/janet-stock/build/janet`. Both are produced from
the same vendored Janet source with the same compiler settings. The separate
source programs perform equivalent work with each language's collection types.

Build first, then run:

```sh
jeep build
_build/janet-stock/build/janet res/bench/run.janet
```

Each workload is warmed up and measured three times; the runner reports the
median and the ratio `Claret time / Janet time`. Values above `1.0x` mean
Claret was slower. The result checksum must agree before a ratio is printed.

Set `CLARET_BENCH_SCALE` to scale iteration counts, or
`CLARET_BENCH_SAMPLES` to change the number of samples. For example, a quick
smoke run is:

```sh
CLARET_BENCH_SCALE=0.05 _build/janet-stock/build/janet res/bench/run.janet
```

The suite covers dynamic 16-element construction, indexed reads, traversal,
`map`, `filter`, and a `map`/`filter`/`reduce` pipeline. It deliberately excludes
process startup and source compilation.
