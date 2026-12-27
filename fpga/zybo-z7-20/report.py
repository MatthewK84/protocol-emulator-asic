#!/usr/bin/env python3
# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""Turn Vivado's own reports into a Markdown table. It never fills in a value.

    python3 report.py build/60

A number that is not in the reports is an error, not a blank.
"""

from __future__ import annotations

import sys
from pathlib import Path

RESOURCES: tuple[tuple[str, str], ...] = (
    ("Slice LUTs", "LUT"),
    ("Slice Registers", "FF"),
    ("Block RAM Tile", "BRAM tile"),
)
TIMING: tuple[str, ...] = ("WNS(ns)", "TNS(ns)", "WHS(ns)", "THS(ns)")


def cells(line: str) -> list[str]:
    return [part.strip() for part in line.strip().strip("|").split("|")]


def utilization(text: str) -> dict[str, tuple[str, str]]:
    """Used and available, found by column name: columns differ by version."""
    found: dict[str, tuple[str, str]] = {}
    header: list[str] = []
    for line in text.splitlines():
        if not line.startswith("|"):
            continue
        row: list[str] = cells(line)
        if "Used" in row and "Available" in row:
            header = row
            continue
        name: str = row[0].rstrip("*")
        wanted: bool = any(name == site for site, _ in RESOURCES)
        if wanted and len(row) == len(header) and name not in found:
            found[name] = (row[header.index("Used")], row[header.index("Available")])
    return found


def timing(text: str) -> dict[str, str]:
    """First row under the WNS header of the design timing summary."""
    lines: list[str] = text.splitlines()
    for index, line in enumerate(lines):
        if "WNS(ns)" in line and "WHS(ns)" in line and index + 2 < len(lines):
            names: list[str] = [part for part in line.split("  ") if part.strip()]
            values: list[str] = lines[index + 2].split()
            table: dict[str, str] = dict(zip([n.strip() for n in names], values))
            return {key: table[key] for key in TIMING if key in table}
    return {}


def table(used: dict[str, tuple[str, str]], slack: dict[str, str]) -> str:
    rows: list[str] = ["| Measurement | Value |", "| --- | --- |"]
    for site, label in RESOURCES:
        if site not in used:
            raise ValueError(f"utilization.rpt has no '{site}' row")
        rows.append(f"| {label} | {used[site][0]} of {used[site][1]} |")
    for key in TIMING:
        if key not in slack:
            raise ValueError(f"timing.rpt has no {key}")
        rows.append(f"| {key} | {slack[key]} |")
    return "\n".join(rows)


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    folder = Path(sys.argv[1])
    try:
        used = utilization((folder / "utilization.rpt").read_text(encoding="utf-8"))
        slack = timing((folder / "timing.rpt").read_text(encoding="utf-8"))
        print(table(used, slack))
    except (OSError, ValueError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
