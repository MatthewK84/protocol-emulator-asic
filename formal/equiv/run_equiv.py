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
    flatten_gold: bool = False
    rewrite_gate: str | None = None
    needs_sram: bool = False


MODULES = [
    ModuleSpec("pe_alu", "comb", ["pe_alu.v"], 4, 2),
    ModuleSpec("pe_decode", "comb", ["pe_decode.v"], 4, 2),
    ModuleSpec("pe_crc", "seq", ["pe_crc.v"], 8, 8),
    ModuleSpec("pe_trig", "seq", ["pe_trig.v"], 8, 8),
    ModuleSpec("pe_watchdog", "seq", ["pe_watchdog.v"], 8, 8, rewrite_gate="watchdog"),
    ModuleSpec("pe_fifo", "seq", ["pe_fifo.v"], 8, 12),
    ModuleSpec("pe_edge_sync", "seq", ["pe_edge_sync.v"], 8, 12),
    ModuleSpec("pe_regfile", "seq", ["pe_regfile.v"], 8, 8),
    ModuleSpec(
        "pe_lane",
        "seq",
        SRC_LANE_DEPS,
        12,
        6,
        flatten_gold=True,
        rewrite_gate="lane",
    ),
    ModuleSpec("host_loader", "seq", ["host_loader.v"], 32, 16, flatten_gold=True),
    ModuleSpec(
        "pe_core",
        "seq",
        SRC_CORE_DEPS,
        8,
        4,
        flatten_gold=True,
        needs_sram=True,
    ),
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


def gold_read_cmd(spec: ModuleSpec, gold_override: Path | None) -> str:
    files: list[str] = []
    if gold_override is not None:
        files.append(str(gold_override))
    else:
        files.extend(str(SRC / name) for name in spec.gold_files)
    if spec.needs_sram:
        files.append(str(HERE / "sram_stub.v"))
    joined = " ".join(files)
    return f"read_verilog -I {SRC} {joined}"


def yosys_script(path: Path, body: str) -> subprocess.CompletedProcess[str]:
    path.write_text(body, encoding="utf-8")
    return run(["yosys", "-s", str(path)], timeout=180)


def prep_side(read_cmd: str, top: str, rename: str, flatten: bool) -> str:
    flat = "flatten; " if flatten else ""
    return (
        f"{read_cmd}\n"
        f"hierarchy -top {top}\n"
        f"rename {top} {rename}\n"
        f"proc; {flat}memory; opt\n"
        f"design -stash {rename}\n"
    )


def try_induct(spec: ModuleSpec, gate: Path, gold_override: Path | None, log: Path) -> tuple[bool, str]:
    script = WORK / f"{spec.name}_induct.ys"
    body = (
        prep_side(gold_read_cmd(spec, gold_override), spec.name, "gold", spec.flatten_gold)
        + prep_side(f"read_verilog {gate}", spec.name, "gate", False)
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
    log.write_text(proc.stdout + proc.stderr, encoding="utf-8")
    ok = proc.returncode == 0 and "Equivalence successfully proven!" in (proc.stdout + proc.stderr)
    unproven = "unproven" in (proc.stdout + proc.stderr) and not ok
    detail = "equiv_make/equiv_simple/equiv_induct"
    if unproven:
        detail += " left unproven cells"
    if proc.returncode != 0 and not ok:
        detail += f" yosys exit {proc.returncode}"
    return ok, detail


def try_bmc(spec: ModuleSpec, gate: Path, gold_override: Path | None, log: Path) -> tuple[bool, str]:
    script = WORK / f"{spec.name}_bmc.ys"
    reset = ""
    if spec.kind == "seq":
        reset = " -set-at 1 in_rst_n 0 -set-at 2 in_rst_n 0"
    body = (
        prep_side(gold_read_cmd(spec, gold_override), spec.name, "gold", spec.flatten_gold)
        + prep_side(f"read_verilog {gate}", spec.name, "gate", False)
        + "design -copy-from gold -as gold gold\n"
        + "design -copy-from gate -as gate gate\n"
        + "miter -equiv -flatten -make_assert gold gate miter\n"
        + "hierarchy -top miter\n"
        + "proc; opt\n"
        + f"sat -verify -prove trigger 0 -seq {spec.bmc_depth} -set-init-zero{reset}\n"
    )
    proc = yosys_script(script, body)
    log.write_text(proc.stdout + proc.stderr, encoding="utf-8")
    text = proc.stdout + proc.stderr
    ok = proc.returncode == 0 and "SUCCESS" in text and "FAIL" not in text.split("Solving")[-1]
    # Yosys prints SUCCESS! on banner too; require the SAT line.
    ok = proc.returncode == 0 and "SAT proof finished - no model found: SUCCESS!" in text
    return ok, f"miter sat -seq {spec.bmc_depth}"


def try_tempinduct(spec: ModuleSpec, gate: Path, gold_override: Path | None, log: Path) -> bool:
    if spec.kind != "seq":
        return False
    script = WORK / f"{spec.name}_kind.ys"
    body = (
        prep_side(gold_read_cmd(spec, gold_override), spec.name, "gold", spec.flatten_gold)
        + prep_side(f"read_verilog {gate}", spec.name, "gate", False)
        + "design -copy-from gold -as gold gold\n"
        + "design -copy-from gate -as gate gate\n"
        + "miter -equiv -flatten -make_assert gold gate miter\n"
        + "hierarchy -top miter\n"
        + "proc; opt\n"
        + f"sat -verify -tempinduct -prove trigger 0 -seq {spec.bmc_depth} -set-init-zero -maxsteps {spec.bmc_depth}\n"
    )
    script.write_text(body, encoding="utf-8")
    try:
        proc = run(["yosys", "-s", str(script)], timeout=90)
    except subprocess.TimeoutExpired:
        log.write_text("tempinduct timed out\n", encoding="utf-8")
        return False
    log.write_text(proc.stdout + proc.stderr, encoding="utf-8")
    text = proc.stdout + proc.stderr
    return proc.returncode == 0 and "SUCCESS" in text and "FAIL" not in text


def prove_module(spec: ModuleSpec, hc_dir: Path, gold_override: Path | None = None) -> dict[str, str]:
    t0 = time.time()
    gate = prepare_gate(spec, hc_dir, WORK / "gate")
    induct_ok, induct_detail = try_induct(
        spec, gate, gold_override, WORK / f"{spec.name}_induct.log"
    )
    if induct_ok:
        method = "equiv_induct" if spec.kind == "seq" else "equiv_simple"
        status = "PROVED k-induction" if spec.kind == "seq" else "PROVED combinational"
        return {
            "module": spec.name,
            "method": method,
            "status": status,
            "notes": induct_detail,
            "runtime": f"{time.time() - t0:.2f}s",
        }

    bmc_ok, bmc_detail = try_bmc(spec, gate, gold_override, WORK / f"{spec.name}_bmc.log")
    if not bmc_ok:
        return {
            "module": spec.name,
            "method": "miter+sat",
            "status": "FAIL",
            "notes": f"{induct_detail}; BMC counterexample or solver failure",
            "runtime": f"{time.time() - t0:.2f}s",
        }

    kind_ok = try_tempinduct(spec, gate, gold_override, WORK / f"{spec.name}_kind.log")
    if kind_ok:
        return {
            "module": spec.name,
            "method": "miter+sat -tempinduct",
            "status": "PROVED k-induction",
            "notes": "output miter temporal induction closed after reset/init-zero",
            "runtime": f"{time.time() - t0:.2f}s",
        }

    reason = (
        f"equiv_induct did not close; BMC depth {spec.bmc_depth} found no counterexample; "
        "k-induction on the output miter did not close"
    )
    if spec.name in ("pe_lane", "pe_core"):
        reason += " (large sequential state)"
    if spec.needs_sram:
        reason += "; SRAM replaced by formal/equiv/sram_stub.v on the src side, Hardcaml uses its RAM"
    return {
        "module": spec.name,
        "method": bmc_detail,
        "status": f"BOUNDED depth {spec.bmc_depth}",
        "notes": reason,
        "runtime": f"{time.time() - t0:.2f}s",
    }


def mutation_test(hc_dir: Path) -> tuple[bool, str]:
    mut_dir = Path(tempfile.mkdtemp(prefix="pe_alu_mut_"))
    try:
        mutated = mut_dir / "pe_alu.v"
        text = (SRC / "pe_alu.v").read_text(encoding="utf-8")
        if "3'd2: result = a & y;" not in text:
            return False, "mutation site missing in src/pe_alu.v"
        mutated.write_text(text.replace("3'd2: result = a & y;", "3'd2: result = a | y;", 1), encoding="utf-8")
        spec = MODULES[0]
        row = prove_module(spec, hc_dir, gold_override=mutated)
        # Mutation must NOT prove. A FAIL or leftover unproven path is required.
        caught = row["status"] == "FAIL" or not row["status"].startswith("PROVED")
        # Stronger: the induct/BMC path must observe a non-equivalence.
        log = (WORK / "pe_alu_induct.log").read_text(encoding="utf-8")
        bmc_log = WORK / "pe_alu_bmc.log"
        bmc_text = bmc_log.read_text(encoding="utf-8") if bmc_log.exists() else ""
        yosys_failed = ("Equivalence successfully proven!" not in log) and (
            "FAIL" in bmc_text or "unproven" in log or row["status"] == "FAIL"
        )
        msg = (
            f"mutated src/pe_alu.v AND->OR in {mutated}; "
            f"suite status={row['status']}; yosys_caught={yosys_failed}"
        )
        return caught and yosys_failed, msg
    finally:
        shutil.rmtree(mut_dir, ignore_errors=True)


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
            rows = list(pool.map(lambda spec: prove_module(spec, hc_dir), specs))
        print()
        print_table(rows)

    mut_ok = True
    mut_msg = "skipped"
    if not args.skip_mutation:
        print("== negative mutation test ==", flush=True)
        mut_ok, mut_msg = mutation_test(hc_dir)
        print(mut_msg)
        print("MUTATION", "CAUGHT" if mut_ok else "MISSED")

    failed = [r for r in rows if r["status"] == "FAIL"]
    if failed or not mut_ok:
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
