# Import Benchmark

This phase targets the first concrete Zig payoff: faster, leaner headless import for `x86-64 ELF`.

The benchmark compares:

- `ghidra-zig import <file> --json`
- upstream Ghidra headless import with `-noanalysis` and a post-script summary

The benchmark does not mutate the upstream branch. Use an installed `analyzeHeadless` binary or create a separate worktree from `origin/master`.

## Quick start

Build the local CLI and generated ELF corpus:

```sh
zig build
./bench/corpus/build_corpus.sh
```

Run the Zig-only smoke benchmark:

```sh
python3 ./bench/import_bench.py
```

Run the upstream comparison benchmark:

```sh
python3 ./bench/import_bench.py \
  --ghidra-headless /path/to/analyzeHeadless
```

If you want a clean source worktree for upstream:

```sh
./bench/setup_upstream_worktree.sh
```

## Notes

- The upstream side uses `bench/ghidra_scripts/ImportSummary.java`.
- The corpus is generated from Zig sources so the inputs are stable and reproducible across hosts.
- The comparison focuses on import-stage metrics first. This is deliberate. The goal is to prove that Zig buys something measurable early, before claiming parity on the broader reverse-engineering stack.
