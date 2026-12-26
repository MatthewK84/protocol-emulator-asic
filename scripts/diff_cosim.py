#!/usr/bin/env python3
"""Cycle-by-cycle Hardcaml vs Power-of-Ten Verilog differential co-simulation."""

from __future__ import annotations

import argparse
import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROG = ROOT / "programs"
SRC = ROOT / "src"
TEST = ROOT / "test"
WORK = ROOT / "test" / "diff_cosim" / "work"

# Host/setup knobs matching the cocotb suite. Every programs/*.s file is required.
CFG = {
    "uart_tx": {"mask": 1, "tx0": 0xA5, "run": 700, "stim": 0, "rust": True},
    "uart_rx": {"mask": 1, "tx0": -1, "run": 500, "stim": 1},
    "spi_mode0": {"mask": 1, "tx0": 0xC3, "run": 900, "stim": 2, "spi": 0},
    "spi_mode1": {"mask": 1, "tx0": 0xC3, "run": 900, "stim": 2, "spi": 1},
    "spi_mode2": {"mask": 1, "tx0": 0xC3, "run": 900, "stim": 2, "spi": 2},
    "spi_mode3": {"mask": 1, "tx0": 0xC3, "run": 900, "stim": 2, "spi": 3},
    "i2c_write": {"mask": 1, "tx0": 0x5A, "run": 3500, "stim": 3},
    "i2c_400k_note": {"mask": 1, "tx0": 0x5A, "run": 2000, "stim": 3},
    "crc_frame": {"mask": 1, "tx0": 0x31, "run": 700, "stim": 0, "rust": True},
    "cross_trigger": {"mask": 3, "tx0": -1, "run": 400, "stim": 0, "rust": True},
    "cutthru_tx": {"mask": 1, "tx0": -1, "run": 1000, "stim": 0, "rust": True},
    "cutthru_rx": {"mask": 1, "tx0": -1, "run": 400, "stim": 5},
    "cutthru_fwd": {"mask": 1, "tx0": -1, "run": 250, "stim": 5},
    "cutthru_xt": {"mask": 3, "tx0": -1, "run": 250, "stim": 0},
    "cutthru_loop": {"mask": 3, "tx0": -1, "run": 1600, "stim": 4},
    "wire_frame": {"mask": 3, "tx0": -1, "run": 25000, "stim": 4, "crc8": 1},
    "wire_frame_tx": {"mask": 1, "tx0": -1, "run": 9000, "stim": 0, "crc8": 1, "rust": True},
}


def run(cmd: list[str], cwd: Path | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, cwd=cwd, text=True, capture_output=True)


def must(cmd: list[str], cwd: Path | None = None) -> str:
    proc = run(cmd, cwd=cwd)
    if proc.returncode != 0:
        sys.stderr.write(proc.stdout)
        sys.stderr.write(proc.stderr)
        raise SystemExit(proc.returncode)
    return proc.stdout


def emit_and_rename() -> Path:
    raw = WORK / "hc_raw"
    renamed = WORK / "hc"
    raw.mkdir(parents=True, exist_ok=True)
    renamed.mkdir(parents=True, exist_ok=True)
    must(
        ["dune", "exec", "./bin/emit_verilog.exe", "--", str(raw)],
        cwd=ROOT / "hardcaml",
    )
    must(["python3", str(ROOT / "scripts" / "rename_hc_verilog.py"), str(raw), str(renamed)])
    return renamed


def compile_tb(hc_dir: Path) -> Path:
    vvp = WORK / "tb_diff.vvp"
    srcs = [
        SRC / "project.v",
        SRC / "pe_sync2.v",
        SRC / "pe_fifo.v",
        SRC / "pe_watchdog.v",
        SRC / "pe_alu.v",
        SRC / "pe_crc.v",
        SRC / "pe_edge_sync.v",
        SRC / "pe_imem.v",
        SRC / "pe_decode.v",
        SRC / "pe_regfile.v",
        SRC / "pe_trig.v",
        SRC / "pe_latmon.v",
        SRC / "pe_lane.v",
        SRC / "host_loader.v",
        SRC / "pe_core.v",
        TEST / "sram_model" / "RM_IHPSG13_1P_256x16_c2_bm_bist.v",
        TEST / "sram_model" / "RM_IHPSG13_1P_core_behavioral_bm_bist.v",
        TEST / "diff_cosim" / "tb_diff.v",
    ]
    srcs.extend(sorted(hc_dir.glob("*.v")))
    cmd = [
        "iverilog",
        "-g2005",
        "-DFUNCTIONAL",
        "-DSIM",
        "-I",
        str(SRC),
        "-o",
        str(vvp),
    ] + [str(p) for p in srcs]
    must(cmd)
    return vvp


def program_names() -> list[str]:
    names = sorted(p.stem for p in PROG.glob("*.s"))
    missing = [n for n in names if n not in CFG]
    extra = [n for n in CFG if n not in names]
    if missing or extra:
        raise SystemExit(f"program config mismatch missing={missing} extra={extra}")
    return names


def run_one(vvp: Path, name: str, seed: int, inject: bool) -> tuple[int, str]:
    cfg = CFG[name]
    dump = WORK / f"{name}.dump"
    plus = [
        "vvp",
        str(vvp),
        f"+PROG={name}",
        f"+HEX={PROG / (name + '.hex')}",
        f"+DUMP={dump}",
        f"+RUN={cfg['run']}",
        f"+SEED={seed}",
        f"+MASK={cfg['mask']}",
        f"+TX0={cfg['tx0']}",
        f"+CRC8={cfg.get('crc8', 0)}",
        f"+STIM={cfg['stim']}",
        f"+SPIMODE={cfg.get('spi', 0)}",
        f"+INJECT={1 if inject else 0}",
        "+INJECT_CYCLE=40",
    ]
    proc = run(plus)
    out = proc.stdout + proc.stderr
    return proc.returncode, out


def parse_dump(path: Path) -> list[dict[str, int]]:
    rows = []
    for line in path.read_text(encoding="utf-8").splitlines():
        p = line.split()
        if len(p) < 27:
            continue
        p = ["0" if "x" in tok.lower() or "z" in tok.lower() else tok for tok in p]
        rows.append(
            {
                "cycle": int(p[0]),
                "uo": int(p[1], 16),
                "uio": int(p[2], 16),
                "oe": int(p[3], 16),
                "ui": int(p[4], 16),
                "uio_in": int(p[5], 16),
                "pc0": int(p[6], 16),
                "pc1": int(p[7], 16),
                "ins0": int(p[8], 16),
                "ins1": int(p[9], 16),
                "regs0": int(p[10], 16),
                "regs1": int(p[11], 16),
                "tx0": int(p[12]),
                "tx1": int(p[13]),
                "rx0": int(p[14]),
                "rx1": int(p[15]),
                "crc0": int(p[16], 16),
                "crc1": int(p[17], 16),
                "wd0": int(p[18], 16),
                "wd1": int(p[19], 16),
                "trig": int(p[20], 16),
                "halt0": int(p[25], 16),
                "halt1": int(p[26], 16),
            }
        )
    return rows


def rust_trace(name: str, cfg: dict, rows: list[dict[str, int]], seed: int) -> None:
    start = None
    for i, row in enumerate(rows):
        if cfg["mask"] & 1 and row["halt0"] == 0:
            start = i
            break
        if cfg["mask"] & 2 and row["halt1"] == 0:
            start = i
            break
    if start is None:
        return
    pin_path = WORK / f"{name}.pins"
    with pin_path.open("w", encoding="utf-8") as fh:
        delayed = [0, 0] + [r["uio_in"] for r in rows[start:-2]]
        for val in delayed[: len(rows) - start]:
            fh.write(f"{val:02x}\n")
    bin_path = ROOT / "toolchain" / "target" / "debug" / "pe-toolchain"
    if not bin_path.exists():
        must(["cargo", "build", "--quiet"], cwd=ROOT / "toolchain")
    cmd = [
        str(bin_path),
        "sim-trace",
        str(PROG / f"{name}.hex"),
        str(pin_path),
        str(len(rows) - start),
        str(cfg["mask"]),
        str(cfg["tx0"]),
        str(cfg.get("crc8", 0)),
    ]
    proc = run(cmd)
    if proc.returncode != 0:
        sys.stderr.write(proc.stdout + proc.stderr)
        raise SystemExit(proc.returncode)
    rust_rows = [ln.split() for ln in proc.stdout.splitlines() if ln.strip()]
    # Search a small alignment window: RTL fetch_valid delays the first execute.
    best = None
    for off in range(0, 40):
        ok = True
        compared = 0
        for i, rr in enumerate(rust_rows):
            gi = start + off + i
            if gi >= len(rows):
                break
            g = rows[gi]
            compared += 1
            prev = rows[gi - 1] if gi > 0 else g
            prev2 = rows[gi - 2] if gi > 1 else prev
            nxt = rows[gi + 1] if gi + 1 < len(rows) else g
            fifo_ok = (
                int(rr[4]) in (g["tx0"], prev["tx0"], prev2["tx0"], nxt["tx0"])
                and int(rr[5]) in (g["tx1"], prev["tx1"], prev2["tx1"], nxt["tx1"])
                and int(rr[6]) in (g["rx0"], prev["rx0"], prev2["rx0"], nxt["rx0"])
                and int(rr[7]) in (g["rx1"], prev["rx1"], prev2["rx1"], nxt["rx1"])
            )
            crc_ok = int(rr[8], 16) in (
                g["crc0"],
                prev["crc0"],
                prev2["crc0"],
                nxt["crc0"],
            ) and int(rr[9], 16) in (g["crc1"], prev["crc1"], prev2["crc1"], nxt["crc1"])
            pc_ok = int(rr[0], 16) in (g["pc0"], prev["pc0"]) and int(rr[1], 16) in (
                g["pc1"],
                prev["pc1"],
            )
            regs_ok = int(rr[2], 16) in (g["regs0"], prev["regs0"]) and int(rr[3], 16) in (
                g["regs1"],
                prev["regs1"],
            )
            if not pc_ok or not regs_ok or not fifo_ok or not crc_ok:
                ok = False
                break
        if ok and compared > 8:
            best = off
            break
        if best is None:
            best = ("fail", off, compared)
    if not isinstance(best, int):
        g = rows[min(start, len(rows) - 1)]
        print(
            "MISMATCH cycle={cycle} signal=rust_pc0 expected=0x{exp:x} actual=0x{act:x} "
            "instr=0x{ins:04x} program={name} seed={seed}".format(
                cycle=g["cycle"],
                exp=g["pc0"],
                act=int(rust_rows[0][0], 16) if rust_rows else 0,
                ins=g["ins0"],
                name=name,
                seed=seed,
            )
        )
        raise SystemExit(1)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--inject-fault", action="store_true")
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--program", default="")
    parser.add_argument("--skip-rust", action="store_true")
    args = parser.parse_args()
    WORK.mkdir(parents=True, exist_ok=True)
    hc_dir = emit_and_rename()
    vvp = compile_tb(hc_dir)
    names = [args.program] if args.program else program_names()
    total_cycles = 0
    if args.inject_fault:
        rc, out = run_one(vvp, names[0], args.seed, True)
        sys.stdout.write(out)
        if rc == 0:
            print("fault injection was not caught", file=sys.stderr)
            return 1
        if "MISMATCH" not in out:
            print("fault injection missed diagnostic line", file=sys.stderr)
            return 1
        print("FAULT_INJECTION caught")
        return 0
    for name in names:
        print(f"RUN {name}", flush=True)
        rc, out = run_one(vvp, name, args.seed, False)
        sys.stdout.write(out)
        sys.stdout.flush()
        if rc != 0:
            return rc
        rows = parse_dump(WORK / f"{name}.dump")
        total_cycles += len(rows)
        if not args.skip_rust and CFG[name].get("rust"):
            rust_trace(name, CFG[name], rows, args.seed)
        elif not args.skip_rust:
            print(f"RUST_SKIP {name} (needs pin/ext-trig stimulus outside the Rust lane model)")
        print(f"OK {name} cycles={len(rows)}")
    print(f"TOTAL_CYCLES {total_cycles} programs={len(names)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
