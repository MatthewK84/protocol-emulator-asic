#!/usr/bin/env python3
"""Cycle-by-cycle co-simulation: src/ Verilog, Hardcaml, and the Rust model.

The testbench compares src/ with Hardcaml on every clock. The Rust model then
replays the same trace and must match src/ exactly on every field.
"""

from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROG = ROOT / "programs"
SRC = ROOT / "src"
TEST = ROOT / "test"
WORK = ROOT / "test" / "diff_cosim" / "work"

# Host/setup knobs matching the cocotb suite. Every programs/*.s file is required.
CFG = {
    "uart_tx": {"mask": 1, "tx0": 0xA5, "run": 700, "stim": 0},
    "uart_rx": {"mask": 1, "tx0": -1, "run": 500, "stim": 1},
    "spi_mode0": {"mask": 1, "tx0": 0xC3, "run": 900, "stim": 2, "spi": 0},
    "spi_mode1": {"mask": 1, "tx0": 0xC3, "run": 900, "stim": 2, "spi": 1},
    "spi_mode2": {"mask": 1, "tx0": 0xC3, "run": 900, "stim": 2, "spi": 2},
    "spi_mode3": {"mask": 1, "tx0": 0xC3, "run": 900, "stim": 2, "spi": 3},
    "frame_burst": {"mask": 1, "tx0": -1, "run": 2300, "stim": 0},
    "uart_loop": {"mask": 3, "tx0": 0xA7, "run": 400, "stim": 0},
    "i2c_write": {"mask": 1, "tx0": 0x5A, "run": 3500, "stim": 3},
    "i2c_400k_note": {"mask": 1, "tx0": 0x5A, "run": 2000, "stim": 3},
    "crc_frame": {"mask": 1, "tx0": 0x31, "run": 700, "stim": 0},
    "crc_stream": {"mask": 3, "tx0": 0x08, "run": 3000, "stim": 4},
    "cross_trigger": {"mask": 3, "tx0": -1, "run": 400, "stim": 0},
    "cutthru_tx": {"mask": 1, "tx0": -1, "run": 1000, "stim": 0},
    "cutthru_rx": {"mask": 1, "tx0": -1, "run": 400, "stim": 5},
    "cutthru_fwd": {"mask": 1, "tx0": -1, "run": 250, "stim": 5},
    "cutthru_xt": {"mask": 3, "tx0": -1, "run": 250, "stim": 0},
    "cutthru_loop": {"mask": 3, "tx0": -1, "run": 1600, "stim": 4},
    "usb_ls": {"mask": 3, "tx0": -1, "tx": "1b16e1011002d2", "run": 4000, "stim": 6},
    "jtag_idcode": {"mask": 3, "tx0": -1, "tx": "0401", "run": 2500, "stim": 6},
    "eth_10baset": {"mask": 3, "tx0": -1, "tx": "02015aff", "run": 6000, "stim": 6},
    "eth_10baset_rx": {"mask": 1, "tx0": -1, "run": 2000, "stim": 5},
    # Transmit buffer on, start level out of reach: the end of the burst starts the frame.
    "eth_tx_10m": {
        "mask": 1, "tx0": -1, "run": 5000, "stim": 7, "crc32": 1,
        "bufctl": 1, "bufstart": 255, "txlen": 64,
    },
    # Receive buffer on: 1,600 bytes overfill it, then the host reads some back.
    "eth_rx_10m": {
        "mask": 1, "tx0": -1, "run": 78500, "stim": 8, "crc32": 2,
        "bufctl": 4, "wirelen": 1600, "rxlen": 24,
    },
    "ws2812": {"mask": 1, "tx0": -1, "tx": "20ff0a", "run": 24000, "stim": 0},
    "onewire": {"mask": 1, "tx0": -1, "tx": "014133", "run": 110000, "stim": 9, "crc8": 1},
    "i2c_regs": {"mask": 1, "tx0": -1, "tx": "02a01000", "run": 9000, "stim": 9},
    "spi_target": {"mask": 1, "tx0": -1, "run": 12000, "stim": 11},
    "swd": {"mask": 1, "tx0": -1, "tx": "03ff9ee7a50000", "run": 12000, "stim": 9, "crc8": 1},
    "ps2_keyboard": {"mask": 1, "tx0": -1, "tx": "1c", "run": 90000, "stim": 9, "crc8": 1},
    "can": {"mask": 3, "tx0": -1, "tx": "1324607f", "run": 12000, "stim": 10, "crc8": 1},
    "frame_guard": {"mask": 3, "tx0": -1, "run": 9000, "stim": 12, "crc8": 2},
    "t55xx": {"mask": 1, "tx0": -1, "tx": "01024000", "run": 185000, "stim": 0},
    "em4305": {"mask": 1, "tx0": -1, "tx": "01024000", "run": 190000, "stim": 0},
    "mdio": {"mask": 1, "tx0": -1, "tx": "508212006086", "run": 6000, "stim": 9},
    "st7735": {"mask": 1, "tx0": -1, "tx": "013a810500", "run": 3000, "stim": 0},
    "usb_power_delivery": {"mask": 3, "tx0": -1, "tx": "02a60300", "run": 36000, "stim": 0, "crc32": 1},
    "wire_frame": {"mask": 3, "tx0": -1, "run": 25000, "stim": 4, "crc8": 1},
    "wire_frame_tx": {"mask": 1, "tx0": -1, "run": 9000, "stim": 0, "crc8": 1},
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


RTL_FILES = (
    "project.v",
    "pe_sync2.v",
    "pe_fifo.v",
    "pe_pktbuf.v",
    "pe_watchdog.v",
    "pe_alu.v",
    "pe_crc.v",
    "pe_edge_sync.v",
    "pe_imem.v",
    "pe_decode.v",
    "pe_regfile.v",
    "pe_trig.v",
    "pe_latmon.v",
    "pe_lane.v",
    "host_loader.v",
    "pe_core.v",
)


def compile_bench(bench: Path, hc_dir: Path, vvp: Path, src: Path = SRC) -> Path:
    """Compile a testbench with src/ RTL, the SRAM model, and renamed Hardcaml RTL."""
    files = [src / name for name in RTL_FILES]
    files += sorted((TEST / "sram_model").glob("*.v"))
    files += [bench, *sorted(hc_dir.glob("*.v"))]
    flags = ["-g2005", "-DFUNCTIONAL", "-DSIM", "-I", str(src), "-I", str(TEST / "diff_cosim")]
    must(["iverilog", *flags, "-o", str(vvp), *map(str, files)])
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
    trace = WORK / f"{name}.trace"
    plus = [
        "vvp",
        str(vvp),
        f"+PROG={name}",
        f"+HEX={PROG / (name + '.hex')}",
        f"+TRACE={trace}",
        f"+RUN={cfg['run']}",
        f"+SEED={seed}",
        f"+MASK={cfg['mask']}",
        f"+TX0={cfg['tx0']}",
        f"+TXN={len(cfg.get('tx', '')) // 2}",
        f"+TXW={cfg.get('tx', '0')}",
        f"+CRC8={cfg.get('crc8', 0)}",
        f"+STIM={cfg['stim']}",
        f"+SPIMODE={cfg.get('spi', 0)}",
        f"+CRC32={cfg.get('crc32', 0)}",
        f"+BUFCTL={cfg.get('bufctl', -1)}",
        f"+BUFSTART={cfg.get('bufstart', 0)}",
        f"+TXLEN={cfg.get('txlen', 0)}",
        f"+RXLEN={cfg.get('rxlen', 0)}",
        f"+WIRELEN={cfg.get('wirelen', 0)}",
        f"+INJECT={1 if inject else 0}",
        "+INJECT_CYCLE=40",
    ]
    proc = run(plus)
    out = proc.stdout + proc.stderr
    return proc.returncode, out


def build_toolchain() -> Path:
    must(["cargo", "build", "--quiet", "--release"], cwd=ROOT / "toolchain")
    return ROOT / "toolchain" / "target" / "release" / "pe-toolchain"


def check_model(tool: Path, name: str) -> tuple[int, str]:
    """Replay the RTL trace in the Rust model. Every field must match every cycle."""
    trace = WORK / f"{name}.trace"
    proc = run([str(tool), "cosim", str(PROG / f"{name}.hex"), str(trace)])
    trace.unlink(missing_ok=True)
    return proc.returncode, proc.stdout + proc.stderr


def check_program(vvp: Path, tool: Path, name: str, seed: int) -> tuple[int, str, int]:
    rc, out = run_one(vvp, name, seed, False)
    if rc != 0:
        return rc, out, 0
    rc, model_out = check_model(tool, name)
    match = re.search(r"MODEL_MATCH cycles=(\d+)", model_out)
    cycles = int(match.group(1)) if match else 0
    return rc if match else 1, out + model_out, cycles


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--inject-fault", action="store_true")
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--program", default="")
    parser.add_argument("--jobs", type=int, default=os.cpu_count() or 1)
    args = parser.parse_args()
    WORK.mkdir(parents=True, exist_ok=True)
    hc_dir = emit_and_rename()
    vvp = compile_bench(TEST / "diff_cosim" / "tb_diff.v", hc_dir, WORK / "tb_diff.vvp")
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
    tool = build_toolchain()
    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        futures = {n: pool.submit(check_program, vvp, tool, n, args.seed) for n in names}
        for name, future in futures.items():
            rc, out, cycles = future.result()
            print(f"RUN {name}\n{out}", end="", flush=True)
            if rc != 0:
                print(f"FAIL {name}", file=sys.stderr)
                return 1
            total_cycles += cycles
    print(f"TOTAL_CYCLES {total_cycles} programs={len(names)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
