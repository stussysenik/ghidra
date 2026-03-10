#!/usr/bin/env python3

from __future__ import annotations

import argparse
import json
import pathlib
import statistics
import subprocess
import sys
import tempfile
import time
import uuid


REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
DEFAULT_CORPUS_DIR = REPO_ROOT / "bench" / "corpus" / "generated"
DEFAULT_CORPUS_BUILDER = REPO_ROOT / "bench" / "corpus" / "build_corpus.sh"
DEFAULT_RESULTS_PATH = REPO_ROOT / "bench" / "results" / "latest-import-bench.json"
DEFAULT_GHIDRA_SCRIPT_DIR = REPO_ROOT / "bench" / "ghidra_scripts"
DEFAULT_ZIG_BINARY = REPO_ROOT / "zig-out" / "bin" / "ghidra-zig"


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Benchmark ghidra-zig import performance against upstream Ghidra headless import.",
    )
    parser.add_argument("--zig-binary", type=pathlib.Path, default=DEFAULT_ZIG_BINARY)
    parser.add_argument("--corpus-dir", type=pathlib.Path, default=DEFAULT_CORPUS_DIR)
    parser.add_argument("--corpus-builder", type=pathlib.Path, default=DEFAULT_CORPUS_BUILDER)
    parser.add_argument("--ghidra-headless", type=pathlib.Path)
    parser.add_argument("--ghidra-script-dir", type=pathlib.Path, default=DEFAULT_GHIDRA_SCRIPT_DIR)
    parser.add_argument("--results", type=pathlib.Path, default=DEFAULT_RESULTS_PATH)
    parser.add_argument("--iterations", type=int, default=7)
    parser.add_argument("--warmup", type=int, default=1)
    parser.add_argument("--timeout-seconds", type=int, default=600)
    parser.add_argument(
        "--skip-zig-build",
        action="store_true",
        help="Do not run `zig build` automatically when the CLI binary is missing.",
    )
    return parser.parse_args()


def run_command(command: list[str], cwd: pathlib.Path | None = None, timeout: int | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        command,
        cwd=cwd,
        check=True,
        text=True,
        capture_output=True,
        timeout=timeout,
    )


def ensure_zig_binary(path: pathlib.Path, skip_build: bool) -> pathlib.Path:
    if path.exists():
        return path
    if skip_build:
        raise FileNotFoundError(f"zig binary not found: {path}")
    run_command(["zig", "build"], cwd=REPO_ROOT)
    if not path.exists():
        raise FileNotFoundError(f"zig build completed but binary is still missing: {path}")
    return path


def collect_corpus_files(corpus_dir: pathlib.Path) -> list[pathlib.Path]:
    if not corpus_dir.exists():
        return []

    ignored_suffixes = {".md", ".json", ".sh", ".zig"}
    files = []
    for path in corpus_dir.rglob("*"):
        if not path.is_file():
            continue
        if path.name.startswith("."):
            continue
        if path.suffix in ignored_suffixes:
            continue
        files.append(path)
    return sorted(files)


def ensure_corpus(corpus_dir: pathlib.Path, corpus_builder: pathlib.Path) -> list[pathlib.Path]:
    files = collect_corpus_files(corpus_dir)
    if files:
        return files

    if not corpus_builder.exists():
        raise FileNotFoundError(f"corpus directory is empty and builder is missing: {corpus_builder}")

    run_command([str(corpus_builder)], cwd=REPO_ROOT)
    files = collect_corpus_files(corpus_dir)
    if not files:
        raise RuntimeError(f"corpus builder produced no benchmark inputs in {corpus_dir}")
    return files


def extract_summary(data: dict[str, object]) -> dict[str, int | str | None]:
    function_seeds = data.get("function_seeds")
    imports = data.get("imports")
    return {
        "format": data.get("format"),
        "entry_point": to_optional_int(data.get("entry_point")),
        "section_count": to_optional_int(data.get("section_count")),
        "segment_count": to_optional_int(data.get("segment_count")),
        "symbol_count": to_optional_int(data.get("symbol_count")),
        "function_seed_count": to_optional_int(data.get("function_seed_count"))
        or len(function_seeds if isinstance(function_seeds, list) else []),
        "import_count": to_optional_int(data.get("import_count"))
        or len(imports if isinstance(imports, list) else []),
        "memory_block_count": to_optional_int(data.get("memory_block_count")),
    }


def to_optional_int(value: object) -> int | None:
    if value is None:
        return None
    if isinstance(value, bool):
        return int(value)
    if isinstance(value, int):
        return value
    if isinstance(value, str) and value.isdigit():
        return int(value)
    return None


def run_zig_import(binary: pathlib.Path, sample: pathlib.Path, timeout: int) -> tuple[float, dict[str, object], dict[str, int | str | None]]:
    start = time.perf_counter()
    completed = run_command([str(binary), "import", str(sample), "--json"], timeout=timeout)
    elapsed = time.perf_counter() - start
    data = json.loads(completed.stdout)
    return elapsed, data, extract_summary(data)


def run_ghidra_import(
    analyze_headless: pathlib.Path,
    script_dir: pathlib.Path,
    sample: pathlib.Path,
    timeout: int,
) -> tuple[float, dict[str, object], dict[str, int | str | None]]:
    with tempfile.TemporaryDirectory(prefix="ghidra-zig-import-bench-") as temp_dir_name:
        temp_dir = pathlib.Path(temp_dir_name)
        summary_path = temp_dir / "summary.json"
        project_root = temp_dir / "project-root"
        project_root.mkdir(parents=True, exist_ok=True)
        project_name = f"import-bench-{uuid.uuid4().hex}"

        command = [
            str(analyze_headless),
            str(project_root),
            project_name,
            "-import",
            str(sample),
            "-overwrite",
            "-deleteProject",
            "-noanalysis",
            "-max-cpu",
            "1",
            "-scriptPath",
            str(script_dir),
            "-postScript",
            "ImportSummary.java",
            str(summary_path),
        ]

        start = time.perf_counter()
        run_command(command, timeout=timeout)
        elapsed = time.perf_counter() - start

        if not summary_path.exists():
            raise RuntimeError(f"upstream Ghidra did not emit a summary file for {sample}")

        data = json.loads(summary_path.read_text(encoding="utf-8"))
        return elapsed, data, extract_summary(data)


def median(values: list[float]) -> float | None:
    if not values:
        return None
    return statistics.median(values)


def percent_gain(baseline: float | None, contender: float | None) -> float | None:
    if baseline is None or contender is None or baseline == 0:
        return None
    return ((baseline - contender) / baseline) * 100.0


def compare_summaries(zig_summary: dict[str, int | str | None], ghidra_summary: dict[str, int | str | None]) -> dict[str, dict[str, int | str | None]]:
    fields = (
        "entry_point",
        "section_count",
        "segment_count",
        "symbol_count",
        "function_seed_count",
        "import_count",
        "memory_block_count",
    )
    comparison: dict[str, dict[str, int | str | None]] = {}
    for field in fields:
        zig_value = zig_summary.get(field)
        ghidra_value = ghidra_summary.get(field)
        if zig_value is None and ghidra_value is None:
            continue
        delta = None
        if isinstance(zig_value, int) and isinstance(ghidra_value, int):
            delta = zig_value - ghidra_value
        comparison[field] = {
            "zig": zig_value,
            "ghidra": ghidra_value,
            "delta": delta,
        }
    return comparison


def benchmark_sample(
    zig_binary: pathlib.Path,
    sample: pathlib.Path,
    iterations: int,
    warmup: int,
    timeout: int,
    ghidra_headless: pathlib.Path | None,
    ghidra_script_dir: pathlib.Path,
) -> dict[str, object]:
    zig_times: list[float] = []
    zig_summary: dict[str, int | str | None] | None = None

    ghidra_times: list[float] = []
    ghidra_summary: dict[str, int | str | None] | None = None

    for run_index in range(warmup + iterations):
        zig_elapsed, _, zig_summary = run_zig_import(zig_binary, sample, timeout)
        if run_index >= warmup:
            zig_times.append(zig_elapsed)

        if ghidra_headless is not None:
            ghidra_elapsed, _, ghidra_summary = run_ghidra_import(
                ghidra_headless,
                ghidra_script_dir,
                sample,
                timeout,
            )
            if run_index >= warmup:
                ghidra_times.append(ghidra_elapsed)

    result: dict[str, object] = {
        "file": str(sample),
        "size_bytes": sample.stat().st_size,
        "zig": {
            "times_seconds": zig_times,
            "median_seconds": median(zig_times),
            "summary": zig_summary,
        },
    }

    if ghidra_headless is not None:
        result["ghidra"] = {
            "times_seconds": ghidra_times,
            "median_seconds": median(ghidra_times),
            "summary": ghidra_summary,
        }
        result["comparison"] = compare_summaries(zig_summary or {}, ghidra_summary or {})
        result["gain_percent"] = percent_gain(median(ghidra_times), median(zig_times))

    return result


def main() -> int:
    args = parse_args()

    zig_binary = ensure_zig_binary(args.zig_binary.resolve(), args.skip_zig_build)
    corpus_files = ensure_corpus(args.corpus_dir.resolve(), args.corpus_builder.resolve())

    ghidra_headless = args.ghidra_headless.resolve() if args.ghidra_headless else None
    ghidra_script_dir = args.ghidra_script_dir.resolve()
    if ghidra_headless is not None and not ghidra_headless.exists():
        raise FileNotFoundError(f"ghidra headless launcher not found: {ghidra_headless}")

    args.results.parent.mkdir(parents=True, exist_ok=True)

    sample_results = []
    all_zig_times: list[float] = []
    all_ghidra_times: list[float] = []

    for sample in corpus_files:
        result = benchmark_sample(
            zig_binary=zig_binary,
            sample=sample,
            iterations=args.iterations,
            warmup=args.warmup,
            timeout=args.timeout_seconds,
            ghidra_headless=ghidra_headless,
            ghidra_script_dir=ghidra_script_dir,
        )
        sample_results.append(result)
        all_zig_times.extend(result["zig"]["times_seconds"])
        if "ghidra" in result:
            all_ghidra_times.extend(result["ghidra"]["times_seconds"])

    output = {
        "schema_version": 1,
        "benchmark": "import",
        "iterations": args.iterations,
        "warmup": args.warmup,
        "zig_binary": str(zig_binary),
        "ghidra_headless": str(ghidra_headless) if ghidra_headless else None,
        "corpus_dir": str(args.corpus_dir.resolve()),
        "samples": sample_results,
        "overall": {
            "zig_median_seconds": median(all_zig_times),
            "ghidra_median_seconds": median(all_ghidra_times) if all_ghidra_times else None,
            "gain_percent": percent_gain(
                median(all_ghidra_times) if all_ghidra_times else None,
                median(all_zig_times),
            ),
        },
    }

    args.results.write_text(json.dumps(output, indent=2, sort_keys=True) + "\n", encoding="utf-8")

    print(f"wrote benchmark results to {args.results}")
    overall = output["overall"]
    print(f"zig median seconds: {overall['zig_median_seconds']}")
    if overall["ghidra_median_seconds"] is not None:
        print(f"ghidra median seconds: {overall['ghidra_median_seconds']}")
        print(f"gain percent: {overall['gain_percent']}")
    else:
        print("ghidra median seconds: not measured")

    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except subprocess.CalledProcessError as error:
        if error.stdout:
            sys.stderr.write(error.stdout)
        if error.stderr:
            sys.stderr.write(error.stderr)
        raise
