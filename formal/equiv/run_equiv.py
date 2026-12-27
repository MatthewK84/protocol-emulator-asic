#!/usr/bin/env python3
"""Formal equivalence of Hardcaml-emitted Verilog against src/ Power-of-Ten RTL.

Hardcaml is the source of truth for the generated side: this runner always
re-emits Verilog with dune and never reads a committed generated netlist.
src/ is never modified. A seeded mutation is applied only to a temporary copy.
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

import correspond

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "src"
HERE = Path(__file__).resolve().parent
WORK = HERE / "work"

SRC_LANE_DEPS = [
    "pe_alu.v",
    "pe_decode.v",
    "pe_crc.v",
    "pe_edge_sync.v",
    "pe_regfile.v",
    "pe_watchdog.v",
    "pe_lane.v",
]

SRC_CORE_DEPS = [
    "pe_alu.v",
    "pe_decode.v",
    "pe_crc.v",
    "pe_edge_sync.v",
    "pe_regfile.v",
    "pe_watchdog.v",
    "pe_fifo.v",
    "pe_pktbuf.v",
    "pe_trig.v",
    "pe_latmon.v",
    "pe_imem.v",
    "pe_lane.v",
    "host_loader.v",
    "pe_core.v",
]


@dataclass
class ModuleSpec:
    name: str
    kind: str
    gold_files: list[str]
    induct_seq: int
    bmc_depth: int
    correspondence: bool = False
    rewrite_gate: str | None = None
    needs_sram: bool = False


MODULES = [
    ModuleSpec("pe_alu", "comb", ["pe_alu.v"], 4, 2),
    ModuleSpec("pe_decode", "comb", ["pe_decode.v"], 4, 2),
    ModuleSpec("pe_crc", "seq", ["pe_crc.v"], 8, 8),
    ModuleSpec("pe_trig", "seq", ["pe_trig.v"], 8, 8),
    ModuleSpec("pe_watchdog", "seq", ["pe_watchdog.v"], 8, 8, rewrite_gate="watchdog"),
    ModuleSpec("pe_fifo", "seq", ["pe_fifo.v"], 8, 12),
    ModuleSpec("pe_pktbuf", "seq", ["pe_pktbuf.v"], 0, 0, correspondence=True, needs_sram=True),
    ModuleSpec("pe_edge_sync", "seq", ["pe_edge_sync.v"], 8, 12),
    ModuleSpec("pe_regfile", "seq", ["pe_regfile.v"], 8, 8),
    ModuleSpec("pe_lane", "seq", SRC_LANE_DEPS, 0, 0, correspondence=True, rewrite_gate="lane"),
    ModuleSpec("host_loader", "seq", ["host_loader.v"], 0, 0, correspondence=True),
    ModuleSpec("pe_core", "seq", SRC_CORE_DEPS, 0, 0, correspondence=True, needs_sram=True),
]


@dataclass
class Mutation:
    """One wrong edit to a copy of src/. The proof of `module` must reject it."""

    module: str
    file: str
    old: str
    new: str


MUTATIONS = [
    Mutation("pe_alu", "pe_alu.v", "3'd2: result = a & y;", "3'd2: result = a | y;"),
    Mutation("pe_lane", "pe_lane.v", "jmp_pin <= f_imm8[1:0];", "jmp_pin <= f_imm8[2:1];"),
    Mutation("host_loader", "host_loader.v", "imem_we    <= 2'b11;", "imem_we    <= 2'b01;"),
    Mutation("pe_core", "pe_imem.v", "addr1 = host_sel ? ((we != 2'd0) ? waddr : raddr_h) : raddr1;", "addr1 = raddr1;"),
    Mutation("pe_pktbuf", "pe_pktbuf.v", "wr_ptr[0] ? 16'hFF00 : 16'h00FF", "wr_ptr[0] ? 16'h00FF : 16'hFF00"),
]


def run(cmd: list[str], cwd: Path | None = None, timeout: int | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        cmd,
        cwd=cwd,
        text=True,
        capture_output=True,
        timeout=timeout,
    )


def must(cmd: list[str], cwd: Path | None = None) -> str:
    proc = run(cmd, cwd=cwd)
    if proc.returncode != 0:
        sys.stderr.write(proc.stdout)
        sys.stderr.write(proc.stderr)
        raise SystemExit(proc.returncode)
    return proc.stdout


def emit_hardcaml(out_dir: Path) -> None:
    out_dir.mkdir(parents=True, exist_ok=True)
    must(
        ["dune", "exec", "./bin/emit_verilog.exe", "--", str(out_dir)],
        cwd=ROOT / "hardcaml",
    )


def rewrite_watchdog(src: Path, dst: Path) -> None:
    text = src.read_text(encoding="utf-8")
    text = text.replace(",\n    count\n", "\n")
    text = text.replace("    output [16:0] count;\n", "")
    text = text.replace("    assign count = count_0;\n", "")
    text = text.replace("count_0", "count")
    dst.write_text(text, encoding="utf-8")


def rewrite_lane(src: Path, dst: Path) -> None:
    text = src.read_text(encoding="utf-8")
    text = text.replace(",\n    dbg_regs,\n    dbg_crc,\n    dbg_wd\n", "\n")
    text = text.replace("    output [63:0] dbg_regs;\n", "")
    text = text.replace("    output [31:0] dbg_crc;\n", "")
    text = text.replace("    output [16:0] dbg_wd;\n", "")
    text = re.sub(r"\n\s*assign dbg_(regs|crc|wd) = .*?;", "", text)
    dst.write_text(text, encoding="utf-8")


def prepare_gate(spec: ModuleSpec, hc_dir: Path, gate_dir: Path) -> Path:
    gate_dir.mkdir(parents=True, exist_ok=True)
    src = hc_dir / f"{spec.name}.v"
    dst = gate_dir / f"{spec.name}.v"
    if spec.rewrite_gate == "watchdog":
        rewrite_watchdog(src, dst)
    elif spec.rewrite_gate == "lane":
        rewrite_lane(src, dst)
    else:
        shutil.copyfile(src, dst)
    return dst


def gold_read_cmd(spec: ModuleSpec, src: Path) -> str:
    files: list[str] = [str(src / name) for name in spec.gold_files]
    if spec.needs_sram:
        files.append(str(HERE / "sram_stub.v"))
    return f"read_verilog -I {src} {' '.join(files)}"


def yosys_script(path: Path, body: str) -> subprocess.CompletedProcess[str]:
    path.write_text(body, encoding="utf-8")
    return run(["yosys", "-s", str(path)], timeout=180)


def prep_side(read_cmd: str, top: str, rename: str) -> str:
    return (
        f"{read_cmd}\n"
        f"hierarchy -top {top}\n"
        f"rename {top} {rename}\n"
        "proc; memory; opt\n"
        f"design -stash {rename}\n"
    )


def try_induct(spec: ModuleSpec, gate: Path, src: Path, work: Path) -> tuple[bool, str]:
    script = work / f"{spec.name}_induct.ys"
    body = (
        prep_side(gold_read_cmd(spec, src), spec.name, "gold")
        + prep_side(f"read_verilog {gate}", spec.name, "gate")
        + "design -copy-from gold -as gold gold\n"
        + "design -copy-from gate -as gate gate\n"
        + "equiv_make gold gate equiv\n"
        + "hierarchy -top equiv\n"
        + "proc; opt\n"
        + "equiv_simple\n"
        + f"equiv_induct -seq {spec.induct_seq}\n"
        + "equiv_status\n"
    )
    proc = yosys_script(script, body)
    (work / f"{spec.name}_induct.log").write_text(proc.stdout + proc.stderr, encoding="utf-8")
    ok = proc.returncode == 0 and "Equivalence successfully proven!" in (proc.stdout + proc.stderr)
    unproven = "unproven" in (proc.stdout + proc.stderr) and not ok
    detail = "equiv_make/equiv_simple/equiv_induct"
    if unproven:
        detail += " left unproven cells"
    if proc.returncode != 0 and not ok:
        detail += f" yosys exit {proc.returncode}"
    return ok, detail


def try_bmc(spec: ModuleSpec, gate: Path, src: Path, work: Path) -> tuple[bool | None, str]:
    """True up to the depth, False with a counterexample, None if Yosys failed."""
    script = work / f"{spec.name}_bmc.ys"
    reset = ""
    if spec.kind == "seq":
        reset = " -set-at 1 in_rst_n 0 -set-at 2 in_rst_n 0"
    body = (
        prep_side(gold_read_cmd(spec, src), spec.name, "gold")
        + prep_side(f"read_verilog {gate}", spec.name, "gate")
        + "design -copy-from gold -as gold gold\n"
        + "design -copy-from gate -as gate gate\n"
        + "miter -equiv -flatten -make_assert gold gate miter\n"
        + "hierarchy -top miter\n"
        + "proc; opt\n"
        + f"sat -verify -prove trigger 0 -seq {spec.bmc_depth} -set-init-zero{reset}\n"
    )
    proc = yosys_script(script, body)
    (work / f"{spec.name}_bmc.log").write_text(proc.stdout + proc.stderr, encoding="utf-8")
    text = proc.stdout + proc.stderr
    detail = f"miter sat -seq {spec.bmc_depth}"
    if proc.returncode == 0 and "SAT proof finished - no model found: SUCCESS!" in text:
        return True, detail
    if "Called with -verify and proof did fail!" in text:
        return False, detail
    return None, detail


def result(spec: ModuleSpec, method: str, status: str, notes: str, start: float) -> dict[str, str]:
    runtime: str = f"{time.time() - start:.2f}s"
    return {"module": spec.name, "method": method, "status": status, "notes": notes, "runtime": runtime}


def prove_by_name(spec: ModuleSpec, gate: Path, src: Path, work: Path, start: float) -> dict[str, str]:
    """Small modules: registers match by name, so equiv_induct closes them."""
    proved, detail = try_induct(spec, gate, src, work)
    if proved and spec.kind == "seq":
        return result(spec, "equiv_induct", "PROVED k-induction", detail, start)
    if proved:
        return result(spec, "equiv_simple", "PROVED combinational", detail, start)
    clean, bounded = try_bmc(spec, gate, src, work)
    if clean is None:
        return result(spec, bounded, "UNPROVEN", f"{detail}; the bounded check failed to run", start)
    if clean:
        return result(spec, bounded, "UNPROVEN", f"{detail}; no counterexample up to that depth", start)
    return result(spec, bounded, "FAIL", f"{detail}; counterexample", start)


def prove_by_correspondence(spec: ModuleSpec, gate: Path, src: Path, work: Path, start: float) -> dict[str, str]:
    """Large modules: ABC finds the matching registers (see correspond.py)."""
    method: str = "scorr + pdr"
    try:
        proved, detail = correspond.prove(
            gold_read_cmd(spec, src), f"read_verilog {gate}", spec.name, work / spec.name
        )
    except (correspond.ToolError, subprocess.TimeoutExpired) as error:
        return result(spec, method, "UNPROVEN", f"tool error: {error}", start)
    if proved:
        return result(spec, method, "PROVED unbounded", detail, start)
    return result(spec, method, "UNPROVEN" if proved is None else "FAIL", detail, start)


def prove_module(spec: ModuleSpec, hc_dir: Path, src: Path, work: Path) -> dict[str, str]:
    start: float = time.time()
    gate: Path = prepare_gate(spec, hc_dir, work / "gate")
    if spec.correspondence:
        return prove_by_correspondence(spec, gate, src, work, start)
    return prove_by_name(spec, gate, src, work, start)


def mutation_test(mutation: Mutation, hc_dir: Path) -> tuple[bool, str]:
    """A mutant must yield a real counterexample. Running out of time does not count."""
    label: str = f"{mutation.file}: {mutation.old} -> {mutation.new}"
    spec: ModuleSpec = next(m for m in MODULES if m.name == mutation.module)
    with tempfile.TemporaryDirectory(prefix="equiv_mut_") as name:
        src: Path = Path(name) / "src"
        shutil.copytree(SRC, src)
        text: str = (src / mutation.file).read_text(encoding="utf-8")
        if text.count(mutation.old) != 1:
            return False, f"{label}: expected one place to edit"
        (src / mutation.file).write_text(text.replace(mutation.old, mutation.new), encoding="utf-8")
        row: dict[str, str] = prove_module(spec, hc_dir, src, Path(name))
    return row["status"] == "FAIL", f"{label}: {row['module']} {row['status']}, {row['notes']}"


def print_table(rows: list[dict[str, str]]) -> None:
    headers = ("module", "method", "status", "runtime", "notes")
    widths = {h: len(h) for h in headers}
    for row in rows:
        for h in headers:
            widths[h] = max(widths[h], len(row[h]))
    fmt = "  ".join(f"{{:{widths[h]}}}" for h in headers)
    print(fmt.format(*headers))
    print(fmt.format(*("-" * widths[h] for h in headers)))
    for row in rows:
        print(fmt.format(*(row[h] for h in headers)))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mutation-only", action="store_true")
    parser.add_argument("--skip-mutation", action="store_true")
    parser.add_argument("--module", action="append", default=[])
    parser.add_argument("--jobs", type=int, default=os.cpu_count() or 1)
    args = parser.parse_args()

    if shutil.which("yosys") is None:
        print("yosys is required", file=sys.stderr)
        return 1

    WORK.mkdir(parents=True, exist_ok=True)
    hc_dir = WORK / "hc"
    emit_hardcaml(hc_dir)

    specs = MODULES
    if args.module:
        wanted = set(args.module)
        specs = [m for m in MODULES if m.name in wanted]
        if not specs:
            print("no matching modules", file=sys.stderr)
            return 1

    rows: list[dict[str, str]] = []
    if not args.mutation_only:
        names = ", ".join(spec.name for spec in specs)
        print(f"== proving {names} with {args.jobs} job(s) ==", flush=True)
        with ThreadPoolExecutor(max_workers=args.jobs) as pool:
            rows = list(pool.map(lambda spec: prove_module(spec, hc_dir, SRC, WORK), specs))
        print_table(rows)

    missed = 0
    if not args.skip_mutation:
        mutations = [m for m in MUTATIONS if not args.module or m.module in args.module]
        print("\n== mutants of src/ that must be rejected ==", flush=True)
        with ThreadPoolExecutor(max_workers=args.jobs) as pool:
            verdicts = list(pool.map(lambda m: mutation_test(m, hc_dir), mutations))
        for caught, message in verdicts:
            print(f"{'CAUGHT' if caught else 'MISSED'}  {message}")
        missed = sum(not caught for caught, _ in verdicts)

    unproven = [row["module"] for row in rows if not row["status"].startswith("PROVED")]
    if unproven:
        print(f"not proved: {', '.join(unproven)}")
    return 1 if unproven or missed else 0


if __name__ == "__main__":
    sys.exit(main())
