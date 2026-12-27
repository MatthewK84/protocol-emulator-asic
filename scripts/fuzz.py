#!/usr/bin/env python3
"""Seeded three-way fuzzing: src/ Verilog, Hardcaml, and the Rust model.

pe-toolchain generates random programs, pins, host frames, and resets. The bench
compares src/ with Hardcaml on every clock while the Rust model replays the same
trace. A failure is shrunk and saved in test/regressions/. Every saved case is
replayed on each run.
"""

from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path

from diff_cosim import ROOT, SRC, TEST, WORK, build_toolchain, compile_bench, emit_and_rename, must

REGRESSIONS = TEST / "regressions"
CASES_PER_RUN = 25
LOAD = 1 << 23
ShrinkStep = tuple[list[str], list[str]]


@dataclass(frozen=True)
class Tools:
    vvp: Path
    rust: Path


@dataclass(frozen=True)
class Outcome:
    ok: bool
    cycles: int
    case: int
    fail_cycle: int
    text: str


def field(pattern: str, text: str, default: int) -> int:
    match = re.search(pattern, text)
    return int(match.group(1)) if match is not None else default


def simulate(tools: Tools, images: Path, stim: Path, cycles: int, work: Path) -> Outcome:
    """Run the bench and stream its trace into the Rust checker through a pipe."""
    pipe = work / "trace"
    os.mkfifo(pipe)
    bench_cmd = [
        "vvp", "-n", str(tools.vvp), f"+IMAGES={images}", f"+STIM={stim}",
        f"+CYCLES={cycles}", f"+TRACE={pipe}",
    ]
    model_cmd = [str(tools.rust), "cosim", str(images), str(pipe), "--coverage"]
    with (work / "bench.log").open("w", encoding="utf-8") as log:
        bench = subprocess.Popen(bench_cmd, stdout=log, stderr=subprocess.STDOUT)
        model = subprocess.run(model_cmd, capture_output=True, text=True, check=False)
        if "MODEL_MATCH" not in model.stdout:
            bench.terminate()
        bench.wait()
    text = (work / "bench.log").read_text(encoding="utf-8") + model.stdout + model.stderr
    passed = "SRC_HARDCAML_MATCH" in text and "MODEL_MATCH" in text
    return Outcome(
        ok=passed,
        cycles=field(r"MODEL_MATCH cycles=(\d+)", text, 0),
        case=field(r"MISMATCH .*?case=(\d+)", text, 0),
        fail_cycle=field(r"MISMATCH .*?cycle=(\d+)", text, cycles),
        text=text,
    )


def run_batch(tools: Tools, seed: int, first: int, cases: int) -> tuple[int, Outcome]:
    with tempfile.TemporaryDirectory(prefix="pe_fuzz_") as tmp:
        work = Path(tmp)
        out = must([
            str(tools.rust), "fuzz", "--seed", str(seed), "--first", str(first),
            "--cases", str(cases), "--out", tmp,
        ])
        cycles = field(r"CYCLES (\d+)", out, 0)
        return first, simulate(tools, work / "images.hex", work / "stim.hex", cycles, work)


def fails(tools: Tools, image: list[str], stim: list[str]) -> Outcome:
    with tempfile.TemporaryDirectory(prefix="pe_shrink_") as tmp:
        work = Path(tmp)
        (work / "i.hex").write_text("\n".join(image) + "\n", encoding="utf-8")
        (work / "s.hex").write_text("\n".join(stim) + "\n", encoding="utf-8")
        return simulate(tools, work / "i.hex", work / "s.hex", len(stim), work)


def shrink_image(tools: Tools, image: list[str], stim: list[str]) -> list[str]:
    """Replace blocks of instructions with NOP while the case still fails."""
    size = 64
    while size >= 1:
        for start in range(0, len(image), size):
            trial = image[:start] + ["0000"] * size + image[start + size:]
            if trial != image and not fails(tools, trial, stim).ok:
                image = trial
        size //= 4
    return image


def shrink_stim(tools: Tools, image: list[str], stim: list[str]) -> list[str]:
    """Drop blocks of clocks, never the load word, while the case still fails."""
    size = max(len(stim) // 2, 1)
    while size >= 4:
        start = 4
        while start < len(stim):
            trial = stim[:start] + stim[start + size:]
            if not fails(tools, image, trial).ok:
                stim = trial
            else:
                start += size
        size //= 2
    return stim


def save_failure(tools: Tools, seed: int, case: int) -> Path:
    with tempfile.TemporaryDirectory(prefix="pe_case_") as tmp:
        must([
            str(tools.rust), "fuzz", "--seed", str(seed), "--first", str(case),
            "--cases", "1", "--out", tmp,
        ])
        image = (Path(tmp) / "images.hex").read_text(encoding="utf-8").split()
        stim = (Path(tmp) / "stim.hex").read_text(encoding="utf-8").split()
    first = fails(tools, image, stim)
    if first.ok:
        raise SystemExit(f"case {case} fails only after earlier cases; replay the whole batch")
    stim = shrink_stim(tools, image, stim[: first.fail_cycle + 2])
    image = shrink_image(tools, image, stim)
    target = REGRESSIONS / f"fuzz_{seed}_{case}.stim"
    target.write_text("\n".join(stim) + "\n", encoding="utf-8")
    target.with_suffix(".hex").write_text("\n".join(image) + "\n", encoding="utf-8")
    kept = sum(1 for word in image if word != "0000")
    print(f"SHRUNK to {len(stim)} clocks and {kept} instructions: {target.relative_to(ROOT)}")
    print(fails(tools, image, stim).text)
    return target


def replay_saved(tools: Tools) -> int:
    failures = 0
    for stim in sorted(REGRESSIONS.glob("*.stim")):
        image = stim.with_suffix(".hex").read_text(encoding="utf-8").split()
        result = fails(tools, image, stim.read_text(encoding="utf-8").split())
        print(f"REPLAY {stim.name} {'PASS' if result.ok else 'FAIL'}")
        failures += 0 if result.ok else 1
    return failures


def merge_coverage(texts: list[str]) -> dict[str, int]:
    bins: dict[str, int] = {}
    for text in texts:
        for name, hits in re.findall(r"^\| ((?:op|host|event) \S+) \| (\d+) \|$", text, re.MULTILINE):
            bins[name] = bins.get(name, 0) + int(hits)
    return bins


def print_summary(seed: int, cases: int, cycles: int, bins: dict[str, int]) -> list[str]:
    missing = [name for name, hits in bins.items() if hits == 0]
    print(f"\nFuzz seed {seed}: {cases} cases, {cycles} clocks, src = Hardcaml = Rust on every clock.")
    print(f"Coverage: {len(bins) - len(missing)} of {len(bins)} bins hit.\n")
    print("| Coverage bin | Hits |\n| --- | --- |")
    for name, hits in bins.items():
        print(f"| {name} | {hits} |")
    return missing


def fuzz(tools: Tools, seed: int, first: int, cases: int, jobs: int) -> int:
    starts = range(first, first + cases, CASES_PER_RUN)
    texts: list[str] = []
    cycles = 0
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        batches = [
            pool.submit(run_batch, tools, seed, start, min(CASES_PER_RUN, first + cases - start))
            for start in starts
        ]
        for batch in batches:
            start, result = batch.result()
            if not result.ok:
                pool.shutdown(wait=False, cancel_futures=True)
                print(result.text[-2000:])
                print(f"FAIL seed={seed} case={start + result.case}")
                save_failure(tools, seed, start + result.case)
                return 1
            texts.append(result.text)
            cycles += result.cycles
    missing = print_summary(seed, cases, cycles, merge_coverage(texts))
    if missing:
        print(f"\nCoverage holes: {', '.join(missing)}")
        return 1
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--first", type=int, default=0, help="first case index, for exact replay")
    parser.add_argument("--cases", type=int, default=200)
    parser.add_argument("--jobs", type=int, default=os.cpu_count() or 1)
    parser.add_argument("--src", type=Path, default=SRC, help="RTL directory under test")
    args = parser.parse_args()
    WORK.mkdir(parents=True, exist_ok=True)
    vvp = WORK / "tb_fuzz.vvp"
    compile_bench(TEST / "fuzz" / "tb_fuzz.v", emit_and_rename(), vvp, args.src.resolve())
    tools = Tools(vvp=vvp, rust=build_toolchain())
    if replay_saved(tools) != 0:
        return 1
    return fuzz(tools, args.seed, args.first, args.cases, args.jobs)


if __name__ == "__main__":
    sys.exit(main())
