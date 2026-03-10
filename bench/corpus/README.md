# Benchmark Corpus

The benchmark corpus is generated from the Zig sources in `bench/corpus/src`.

Why generated inputs:

- the files are real `x86-64 ELF` executables and a shared library
- the corpus is reproducible on any host with Zig, including non-Linux development machines
- the sources live in-repo, so the benchmark inputs are stable and reviewable

Generate the corpus:

```sh
./bench/corpus/build_corpus.sh
```

Generated files are written to `bench/corpus/generated`.
