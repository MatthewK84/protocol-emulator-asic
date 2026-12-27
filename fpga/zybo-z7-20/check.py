#!/usr/bin/env python3
# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""Checks that need no Vivado: pins against a master XDC, ports, and report.py."""

from __future__ import annotations

import re
import sys
from pathlib import Path

import report

BOARD: Path = Path(__file__).resolve().parent
PIN = re.compile(r"PACKAGE_PIN\s+(\w+).*?get_ports\s*\{\s*([\w\[\]]+)")
# Pmod JB names in Digilent's file, in pin order 1-4 then 7-10.
JB: tuple[str, ...] = (
    "jb_cs_n", "jb_mosi", "jb_miso", "jb_sck", "jb_run", "jb_step", "jb_ext_trig", "jb_ready",
)

# Layout copied from Vivado, numbers invented for this test. Not a result.
FAKE_UTILIZATION: str = """
| Site Type | Used | Fixed | Prohibited | Available | Util% |
| Slice LUTs* | 1 | 0 | 0 | 10 | 10.00 |
| Slice Registers | 2 | 0 | 0 | 20 | 10.00 |
| Site Type | Used | Fixed | Available | Util% |
| Block RAM Tile | 3 | 0 | 30 | 10.00 |
"""
FAKE_TIMING: str = """
    WNS(ns)      TNS(ns)  TNS Failing Endpoints  TNS Total Endpoints      WHS(ns)      THS(ns)  THS Failing Endpoints  THS Total Endpoints
    -------      -------  ---------------------  -------------------      -------      -------  ---------------------  -------------------
      4.000        5.000                      0                    1        6.000        7.000                      0                    1
"""


def pins(path: Path) -> dict[str, str]:
    return {port: pin for pin, port in PIN.findall(path.read_text(encoding="utf-8"))}


def top_ports() -> set[str]:
    """Every port bit of zybo_top."""
    text: str = (BOARD / "rtl" / "zybo_top.v").read_text(encoding="utf-8")
    found: set[str] = set()
    for msb, name in re.findall(r"(?:input|output|inout)\s+wire\s+(?:\[(\d+):0\])?\s*(\w+)", text):
        found |= {f"{name}[{i}]" for i in range(int(msb) + 1)} if msb else {name}
    return found


def problems(master: Path | None) -> list[str]:
    ours: dict[str, str] = pins(BOARD / "zybo_z7_20.xdc")
    found: list[str] = [f"port without a pin: {port}" for port in sorted(top_ports() - set(ours))]
    found += [f"pin for a missing port: {port}" for port in sorted(set(ours) - top_ports())]
    if len(set(ours.values())) != len(ours):
        found.append("two ports share a pin")
    if master is not None:
        theirs: dict[str, str] = pins(master)
        renamed: dict[str, str] = {name: f"jb[{i}]" for i, name in enumerate(JB)}
        for port, pin in ours.items():
            expected: str | None = theirs.get(renamed.get(port, port))
            if expected != pin:
                found.append(f"{port}: {pin} here, {expected} in {master.name}")
    text: str = report.table(report.utilization(FAKE_UTILIZATION), report.timing(FAKE_TIMING))
    for want in ("| LUT | 1 of 10 |", "| BRAM tile | 3 of 30 |", "| WNS(ns) | 4.000 |", "| WHS(ns) | 6.000 |"):
        if want not in text:
            found.append(f"report.py lost {want}")
    return found


def main() -> int:
    master: Path | None = Path(sys.argv[1]) if len(sys.argv) > 1 else None
    found: list[str] = problems(master)
    for line in found:
        print(f"FAIL {line}")
    if not found:
        print(f"PASS pins, ports, and report parser{' against ' + master.name if master else ''}")
    return int(bool(found))


if __name__ == "__main__":
    sys.exit(main())
