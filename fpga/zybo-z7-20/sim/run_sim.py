#!/usr/bin/env python3
# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""Simulate the Zybo wrapper: it must pass wired, pass again with SW1 up, and fail with a jumper or the ROM missing."""

from __future__ import annotations

import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path

BOARD: Path = Path(__file__).resolve().parents[1]
SRC: Path = BOARD.parents[1] / "src"
ROM_WORDS: int = 4096


@dataclass(frozen=True)
class Case:
    """One run: which jumper is left out, what the ROM holds, and the verdict."""

    name: str
    cut: int
    rom: str
    want: str
    laps: int = 0


# Vivado fills block RAM with zeros when the ROM file is missing.
CASES: tuple[Case, ...] = (
    Case("wired", 0, "script", "SELFTEST PASS tests=7 passes=1"),
    Case("repeat, SW1 up", 0, "script", "SELFTEST PASS tests=7 passes=2", laps=2),
    Case("no JE1-JE7", 1, "script", "SELFTEST FAIL test=1"),
    Case("no JE2-JE3", 2, "script", "SELFTEST FAIL test=2"),
    Case("no codec", 4, "script", "SELFTEST FAIL test=7"),
    Case("empty ROM", 0, "zeros", "SELFTEST FAIL test=0"),
)


def compile_bench(work: Path, *extra: Path, tops: tuple[str, ...] = ("tb_zybo",)) -> Path:
    vvp: Path = work / "tb.vvp"
    sources: list[Path] = [p for p in sorted(SRC.glob("*.v")) if p.name != "sram_bb.v"]
    sources += sorted((BOARD / "rtl").glob("*.v")) + [BOARD / "sim" / "tb_zybo.v", *extra]
    subprocess.run([sys.executable, str(BOARD / "selftest.py"), "-o", str(work / "selftest.hex")], check=True)
    command: list[str] = ["iverilog", "-g2012", "-I", str(SRC), "-o", str(vvp)]
    command += [part for top in tops for part in ("-s", top)]
    subprocess.run(command + [str(p) for p in sources], check=True)
    return vvp


def run_case(vvp: Path, case: Case) -> str:
    folder: Path = vvp.parent
    if case.rom == "zeros":
        folder = vvp.parent / "empty"
        folder.mkdir()
        (folder / "selftest.hex").write_text("00000\n" * ROM_WORDS, encoding="utf-8")
    done = subprocess.run(
        ["vvp", "-n", str(vvp), f"+cut={case.cut}", f"+laps={case.laps}"],
        cwd=folder, capture_output=True, text=True, check=True, timeout=300,
    )
    return done.stdout.strip()


def main() -> int:
    with tempfile.TemporaryDirectory() as name:
        vvp: Path = compile_bench(Path(name))
        with ThreadPoolExecutor(max_workers=len(CASES)) as pool:
            outputs: list[str] = list(pool.map(lambda case: run_case(vvp, case), CASES))
    status: int = 0
    for case, got in zip(CASES, outputs):
        ok: bool = got.startswith(case.want)
        print(f"{'ok  ' if ok else 'FAIL'} {case.name}: {got}")
        status |= int(not ok)
    return status


if __name__ == "__main__":
    sys.exit(main())
