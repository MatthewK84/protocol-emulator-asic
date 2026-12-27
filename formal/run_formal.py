#!/usr/bin/env python3
"""Run every SymbiYosys job, report the exact proof mode, and test the proofs.

Each job must pass both the base case and k-induction, so a PASS holds for all
time, not for a bounded number of clocks. Each mutant then breaks one line of
RTL, and the matching proof must fail. A proof that survives its mutant proves
nothing and fails this script.
"""

from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TIMEOUT_S = 900


@dataclass(frozen=True)
class Mutant:
    job: str
    file: str
    old: str
    new: str


@dataclass(frozen=True)
class Result:
    name: str
    status: str
    depth: str
    seconds: float
    detail: str


MUTANTS: tuple[Mutant, ...] = (
    Mutant("fifo", "pe_fifo.v", "push && !full;", "push;"),
    Mutant("pktbuf", "pe_pktbuf.v", "(stored != BYTES)", "1'b1"),
    Mutant("pktbuf", "pe_pktbuf.v", "wr_ptr[0] ? 16'hFF00 : 16'h00FF", "16'hFFFF"),
    Mutant("pktbuf", "pe_pktbuf.v", "(rd_ptr == LAST) ? 11'd0 :", ""),
    Mutant("pktbuf", "pe_pktbuf.v", "may_read && !write", "!write"),
    Mutant("watchdog", "pe_watchdog.v", "armed && (count == 17'd0);", "(count == 17'd0);"),
    Mutant("latmon", "pe_latmon.v", "(sample < min_lat)", "(sample > min_lat)"),
    Mutant("crc", "pe_crc.v", "(msb ^ step_bit)", "msb"),
    Mutant("edge_sync", "pe_edge_sync.v", "err_q     <= (ones >= 3'd6)", "err_q     <= (ones >= 3'd5)"),
    Mutant("leaf", "pe_trig.v", "~(clr0[0] | clr1[0])", "~(clr0[0])"),
    Mutant("lane", "pe_lane.v", "(exec_ok && (opcode == PE_OP_TRIG) && instr[10]) ||", ""),
    Mutant("lane", "pe_lane.v", "npc = jmp_take ? f_imm8 : (pc + 8'd1);", "npc = f_imm8;"),
    Mutant("lane", "pe_lane.v", "fifo_go && !fifo_pull && !rx_full", "fifo_go && !fifo_pull"),
    Mutant("host_loader", "host_loader.v", "rx_pop  <= !pop_empty;", "rx_pop  <= 1'b1;"),
    Mutant("host_loader", "host_loader.v", "burst_live <= !pop_empty;", "burst_live <= 1'b1;"),
    Mutant("host_loader", "host_loader.v", "sck_rise && (bit_cnt == 3'd0)", "sck_rise"),
    Mutant("top", "pe_core.v", "if (!core_rst_n || host_sel) begin", "if (!core_rst_n) begin"),
    Mutant("top", "pe_core.v", "ena ? {pin_oe1, pin_oe0} : 8'd0", "{pin_oe1, pin_oe0}"),
)


def job_names() -> list[str]:
    return sorted(path.stem for path in (ROOT / "formal").glob("*.sby"))


def option(job: str, key: str) -> str:
    text = (ROOT / "formal" / f"{job}.sby").read_text(encoding="utf-8")
    match = re.search(rf"^{key}\s+(\S+)", text, re.MULTILINE)
    return match.group(1) if match is not None else "?"


def run_sby(formal_dir: Path, job: str, work: Path) -> tuple[str, str]:
    """Return (PASS|FAIL|UNKNOWN|ERROR|TIMEOUT, log)."""
    cmd = ["sby", "-f", "-d", str(work), f"{job}.sby"]
    try:
        proc = subprocess.run(
            cmd, cwd=formal_dir, capture_output=True, text=True, timeout=TIMEOUT_S, check=False
        )
    except subprocess.TimeoutExpired:
        return "TIMEOUT", f"no result in {TIMEOUT_S} s"
    log = proc.stdout + proc.stderr
    match = re.search(r"DONE \((\w+), rc=", log)
    return (match.group(1) if match is not None else "ERROR"), log


def prove(job: str) -> Result:
    began = time.monotonic()
    with tempfile.TemporaryDirectory(prefix=f"sby_{job}_") as tmp:
        status, log = run_sby(ROOT / "formal", job, Path(tmp) / "work")
    unbounded = "successful proof by k-induction" in log
    if option(job, "mode") != "prove" or (status == "PASS" and not unbounded):
        status = "NOT UNBOUNDED"
    if status != "PASS":
        print(log, file=sys.stderr)
    return Result(job, status, option(job, "depth"), time.monotonic() - began, "")


def mutate(mutant: Mutant) -> Result:
    began = time.monotonic()
    label = f"{mutant.file}: `{mutant.old}`"
    with tempfile.TemporaryDirectory(prefix=f"mut_{mutant.job}_") as tmp:
        root = Path(tmp)
        shutil.copytree(ROOT / "src", root / "src")
        shutil.copytree(ROOT / "formal", root / "formal", ignore=shutil.ignore_patterns("equiv"))
        target = root / "src" / mutant.file
        text = target.read_text(encoding="utf-8")
        if mutant.old not in text:
            return Result(mutant.job, "STALE MUTANT", "", 0.0, label)
        target.write_text(text.replace(mutant.old, mutant.new, 1), encoding="utf-8")
        status, _ = run_sby(root / "formal", mutant.job, root / "work")
    caught = "CAUGHT" if status in ("FAIL", "UNKNOWN") else f"MISSED ({status})"
    return Result(mutant.job, caught, "", time.monotonic() - began, label)


def print_proofs(rows: list[Result]) -> None:
    print("| Job | Mode | Induction depth | Result | Seconds |")
    print("| --- | --- | --- | --- | --- |")
    for row in rows:
        print(f"| {row.name} | prove (unbounded) | {row.depth} | {row.status} | {row.seconds:.1f} |")


def print_mutants(rows: list[Result]) -> None:
    print("\n| Job | Broken line | Result |")
    print("| --- | --- | --- |")
    for row in rows:
        print(f"| {row.name} | {row.detail.replace('|', chr(92) + '|')} | {row.status} |")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--job", action="append", default=[], help="run only these jobs")
    parser.add_argument("--skip-mutation", action="store_true")
    parser.add_argument("--jobs", type=int, default=os.cpu_count() or 1)
    args = parser.parse_args()
    if shutil.which("sby") is None:
        print("sby not found on PATH", file=sys.stderr)
        return 1
    names = args.job or job_names()
    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        proofs = list(pool.map(prove, names))
        chosen = [m for m in MUTANTS if m.job in names and not args.skip_mutation]
        mutants = list(pool.map(mutate, chosen))
    print_proofs(proofs)
    if mutants:
        print_mutants(mutants)
    good = all(r.status == "PASS" for r in proofs) and all(r.status == "CAUGHT" for r in mutants)
    return 0 if good else 1


if __name__ == "__main__":
    raise SystemExit(main())
