#!/usr/bin/env python3
"""Print post-route timing and electrical checks from a LibreLane metrics.json.

Exits non-zero if any corner has a setup or hold violation, so a CI job that
hardens at a given clock period passes only when that period really closed.
"""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path

CHECKS: tuple[tuple[str, str], ...] = (
    ("Setup slack ns", "timing__setup__ws"),
    ("Hold slack ns", "timing__hold__ws"),
    ("Setup violations", "timing__setup_vio__count"),
    ("Hold violations", "timing__hold_vio__count"),
    ("Max slew violations", "design__max_slew_violation__count"),
    ("Max cap violations", "design__max_cap_violation__count"),
)
TOTALS: tuple[tuple[str, str], ...] = (
    ("Standard cell utilization", "design__instance__utilization"),
    ("Standard cells", "design__instance__count__stdcell"),
    ("Route DRC errors", "route__drc_errors"),
    ("LVS errors", "design__lvs_error__count"),
    ("Illegal overlaps", "magic__illegal_overlap__count"),
    ("Antenna violating nets", "route__antenna_violation__count"),
)


def corners(metrics: dict[str, object]) -> list[str]:
    found: set[str] = set()
    for key in metrics:
        match = re.fullmatch(r"timing__setup__ws__corner:(\S+)", key)
        if match is not None:
            found.add(match.group(1))
    return sorted(found)


def report(metrics: dict[str, object]) -> list[str]:
    names = corners(metrics)
    lines = ["| Check | " + " | ".join(names) + " |", "| --- |" + " --- |" * len(names)]
    for label, key in CHECKS:
        cells = [str(metrics.get(f"{key}__corner:{name}", "n/a")) for name in names]
        lines.append(f"| {label} | " + " | ".join(cells) + " |")
    lines += ["", "| Total | Value |", "| --- | --- |"]
    lines += [f"| {label} | {metrics.get(key, 'n/a')} |" for label, key in TOTALS]
    return lines


def violations(metrics: dict[str, object]) -> int:
    total = 0
    for name in corners(metrics):
        for key in ("timing__setup_vio__count", "timing__hold_vio__count"):
            total += int(str(metrics.get(f"{key}__corner:{name}", 0)))
    return total


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print("usage: timing_report.py <metrics.json>", file=sys.stderr)
        return 2
    path = Path(argv[1])
    if not path.is_file():
        print(f"no metrics at {path}: the harden did not finish", file=sys.stderr)
        return 1
    metrics: dict[str, object] = json.loads(path.read_text(encoding="utf-8"))
    if not corners(metrics):
        print("metrics.json has no per-corner setup slack", file=sys.stderr)
        return 1
    print("\n".join(report(metrics)))
    count = violations(metrics)
    print(f"\nSetup plus hold violations over all corners: {count}")
    return 0 if count == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
