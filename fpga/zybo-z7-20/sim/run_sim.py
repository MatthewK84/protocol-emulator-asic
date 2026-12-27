#!/usr/bin/env python3
# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""Simulate the Zybo wrapper: it must pass wired and fail with a jumper missing."""

from __future__ import annotations

import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

BOARD: Path = Path(__file__).resolve().parents[1]
SRC: Path = BOARD.parents[1] / "src"
CASES: tuple[tuple[int, str], ...] = (
    (0, "SELFTEST PASS tests=6"),
    (1, "SELFTEST FAIL test=1"),
    (2, "SELFTEST FAIL test=2"),
)


def compile_bench(work: Path) -> Path:
    vvp: Path = work / "tb.vvp"
    sources: list[Path] = [p for p in sorted(SRC.glob("*.v")) if p.name != "sram_bb.v"]
    sources += sorted((BOARD / "rtl").glob("*.v")) + [BOARD / "sim" / "tb_zybo.v"]
    subprocess.run([sys.executable, str(BOARD / "selftest.py"), "-o", str(work / "selftest.hex")], check=True)
    command: list[str] = ["iverilog", "-g2012", "-I", str(SRC), "-s", "tb_zybo", "-o", str(vvp)]
    subprocess.run(command + [str(p) for p in sources], check=True)
    return vvp


def run_case(vvp: Path, cut: int) -> str:
    done = subprocess.run(
        ["vvp", "-n", str(vvp), f"+cut={cut}"],
        cwd=vvp.parent, capture_output=True, text=True, check=True, timeout=300,
    )
    return done.stdout.strip()


def main() -> int:
    with tempfile.TemporaryDirectory() as name:
        vvp: Path = compile_bench(Path(name))
        with ThreadPoolExecutor(max_workers=len(CASES)) as pool:
            outputs: list[str] = list(pool.map(lambda case: run_case(vvp, case[0]), CASES))
    status: int = 0
    for (cut, want), got in zip(CASES, outputs):
        ok: bool = got.startswith(want)
        print(f"{'ok  ' if ok else 'FAIL'} missing jumper {cut or 'none'}: {got}")
        status |= int(not ok)
    return status


if __name__ == "__main__":
    sys.exit(main())
