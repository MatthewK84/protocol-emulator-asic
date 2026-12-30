#!/usr/bin/env python3
# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""Compare what the chip did on the board with what the simulation says it does.

uart.csv: the outputs must match on every clock. codec.csv: the outputs must make the same
changes in the same order. Their times may differ there, because the program waits for the
clock line to rise, and a real wire rises later than a simulated one.
"""

from __future__ import annotations

import argparse
import subprocess
import sys
import tempfile
from itertools import groupby
from pathlib import Path

SIM: Path = Path(__file__).resolve().parent
sys.path[:0] = [str(SIM), str(SIM.parent)]

import run_sim
from decode_capture import Recording, load

BEFORE: int = 1000  # clocks that capture.tcl keeps from before the trigger
UART_TRIGGER, CODEC_TRIGGER = 0x01, 0x02
Outputs = list[tuple[int, int]]


def simulated(work: Path) -> Outputs:
    """uio_out and uio_oe on every clock of one good pass."""
    vvp: Path = run_sim.compile_bench(work, SIM / "dump_pins.v", tops=("tb_zybo", "dump_pins"))
    verdict: str = run_sim.run_case(vvp, run_sim.CASES[0])
    if not verdict.startswith(run_sim.CASES[0].want):
        raise ValueError(f"the simulation did not pass: {verdict}")
    lines: list[str] = (work / "pins.txt").read_text(encoding="ascii").split()
    known: list[str] = [line.replace("x", "0").replace("X", "0") for line in lines]
    return [(int(line[:2], 16), int(line[2:], 16)) for line in known]


def window(outputs: Outputs, trigger: int, length: int) -> Outputs:
    """The part the ILA would have kept."""
    hit: int = next(i for i, (_, driven) in enumerate(outputs) if driven == trigger)
    cut: Outputs = outputs[hit - BEFORE : hit - BEFORE + length]
    return cut + [outputs[-1]] * (length - len(cut))


def board(recording: Recording) -> Outputs:
    return list(zip(recording.out, recording.driven))


def changes(outputs: Outputs) -> Outputs:
    return [value for value, _ in groupby(outputs)][1:]


def check(folder: Path, model: Outputs) -> bool:
    uart: Outputs = board(load(folder / "uart.csv"))
    want: Outputs = window(model, UART_TRIGGER, len(uart))
    wrong: int = sum(a != b for a, b in zip(uart, want))
    print(f"{'FAIL' if wrong else 'PASS'} uart: outputs match the simulation on {len(uart) - wrong} of {len(uart)} clocks")
    codec: Outputs = board(load(folder / "codec.csv"))
    seen: Outputs = changes(codec)
    same: bool = seen == changes(window(model, CODEC_TRIGGER, len(codec)))
    print(f"{'PASS' if same else 'FAIL'} codec: {len(seen)} output changes, "
          f"{'in the same order as' if same else 'not the same as'} in the simulation")
    return same and wrong == 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path, nargs="?", default=SIM.parent / "results")
    folder: Path = parser.parse_args().folder
    try:
        with tempfile.TemporaryDirectory() as name:
            model: Outputs = simulated(Path(name))
        passed: bool = check(folder, model)
    except (OSError, ValueError, StopIteration, subprocess.SubprocessError) as error:
        print(f"error: {error!r}", file=sys.stderr)
        return 1
    return int(not passed)


if __name__ == "__main__":
    sys.exit(main())
