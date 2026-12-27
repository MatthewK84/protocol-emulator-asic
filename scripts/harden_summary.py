#!/usr/bin/env python3
"""Write docs/harden.json, the hardening numbers used by the images and the site.

Input is a LibreLane run directory, for example an unpacked GDS_logs artifact:

    python3 scripts/harden_summary.py runs/wokwi --commit SHA --run RUN_ID \
        --gl-tests "TESTS=1 PASS=1 FAIL=0 SKIP=0"
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "docs" / "harden.json"
CORNERS: tuple[tuple[str, str], ...] = (
    ("slow", "nom_slow_1p08V_125C"),
    ("typ", "nom_typ_1p20V_25C"),
    ("fast", "nom_fast_1p32V_m40C"),
)
PER_CORNER: tuple[tuple[str, str], ...] = (
    ("setup_slack_ns", "timing__setup__ws"),
    ("hold_slack_ns", "timing__hold__ws"),
    ("setup_violations", "timing__setup_vio__count"),
    ("hold_violations", "timing__hold_vio__count"),
    ("max_slew", "design__max_slew_violation__count"),
    ("max_cap", "design__max_cap_violation__count"),
    ("max_fanout", "design__max_fanout_violation__count"),
)
CELLS: tuple[tuple[str, str], ...] = (
    ("Fill cells", "fill_cell"),
    ("Multi-input combinational", "multi_input_combinational_cell"),
    ("SRAM macros", "macro"),
    ("Sequential", "sequential_cell"),
    ("Timing repair buffer", "timing_repair_buffer"),
    ("Buffer", "buffer"),
    ("Clock buffer", "clock_buffer"),
    ("Inverter", "inverter"),
    ("Antenna", "antenna_cell"),
    ("Clock inverter", "clock_inverter"),
)
TOTALS: tuple[tuple[str, str], ...] = (
    ("std_cells", "design__instance__count__stdcell"),
    ("core_area_um2", "design__core__area"),
    ("die_area_um2", "design__die__area"),
    ("total_area_um2", "design__instance__area"),
    ("route_drc_errors", "route__drc_errors"),
    ("lvs_errors", "design__lvs_error__count"),
    ("illegal_overlaps", "magic__illegal_overlap__count"),
    ("power_grid_violations", "design__power_grid_violation__count"),
    ("antenna_nets", "antenna__violating__nets"),
)
IR_FIELDS: tuple[tuple[str, str], ...] = (
    ("avg_v", "Average IR drop"),
    ("worst_v", "Worstcase IR drop"),
    ("power_w", "Total power"),
)


def number(metrics: dict[str, object], key: str) -> int | float:
    value = metrics.get(key)
    if not isinstance(value, (int, float)):
        raise ValueError(f"metrics.json has no number for {key}")
    return value


def per_corner(metrics: dict[str, object]) -> dict[str, dict[str, int | float]]:
    result: dict[str, dict[str, int | float]] = {}
    for name, corner in CORNERS:
        result[name] = {label: number(metrics, f"{key}__corner:{corner}") for label, key in PER_CORNER}
    return result


def cell_table(metrics: dict[str, object]) -> list[dict[str, object]]:
    rows: list[dict[str, object]] = []
    for label, name in CELLS:
        count = number(metrics, f"design__instance__count__class:{name}")
        area = number(metrics, f"design__instance__area__class:{name}")
        rows.append({"type": label, "count": count, "area_um2": area})
    return rows


def ir_drop(report: str) -> dict[str, dict[str, str]]:
    result: dict[str, dict[str, str]] = {}
    for block in re.split(r"#+ IR report #+", report)[1:]:
        net = re.search(r"^Net\s*:\s*(\S+)", block, re.MULTILINE)
        if net is None:
            raise ValueError("irdrop.rpt has a block with no net name")
        values: dict[str, str] = {}
        for label, title in IR_FIELDS:
            found = re.search(rf"^{title}\s*:\s*(\S+)", block, re.MULTILINE)
            if found is None:
                raise ValueError(f"irdrop.rpt has no '{title}' for {net.group(1)}")
            values[label] = found.group(1)
        result[net.group(1)] = values
    return result


def fmax(run_dir: Path) -> dict[str, float]:
    result: dict[str, float] = {}
    for name, corner in CORNERS:
        logs = sorted(run_dir.glob(f"*-openroad-stapostpnr/{corner}/sta.log"))
        if not logs:
            raise ValueError(f"no post-route sta.log for {corner}")
        found = re.search(r"fmax = ([0-9.]+)", logs[-1].read_text(encoding="utf-8"))
        if found is None:
            raise ValueError(f"no fmax in {logs[-1]}")
        result[name] = float(found.group(1))
    return result


def summary(run_dir: Path, commit: str, run: str, gl_tests: str) -> dict[str, object]:
    metrics = json.loads((run_dir / "final" / "metrics.json").read_text(encoding="utf-8"))
    reports = sorted(run_dir.glob("*-openroad-irdropreport/irdrop.rpt"))
    if not reports:
        raise ValueError(f"no irdrop.rpt under {run_dir}")
    config = json.loads((ROOT / "src" / "config.json").read_text(encoding="utf-8"))
    totals = {label: number(metrics, key) for label, key in TOTALS}
    fill = number(metrics, "design__instance__area__class:fill_cell")
    return {
        "commit": commit,
        "run": run,
        "gl_tests": gl_tests,
        "clock_period_ns": config["CLOCK_PERIOD"],
        "corners": per_corner(metrics),
        "fmax_estimate_mhz": fmax(run_dir),
        "ir_drop": ir_drop(reports[-1].read_text(encoding="utf-8")),
        "cells": cell_table(metrics),
        **totals,
        "active_area_um2": round(totals["total_area_um2"] - fill, 2),
        "active_pct": round(100 * (totals["total_area_um2"] - fill) / totals["total_area_um2"], 1),
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("run_dir", type=Path)
    parser.add_argument("--commit", required=True)
    parser.add_argument("--run", required=True)
    parser.add_argument("--gl-tests", required=True)
    args = parser.parse_args()
    try:
        data = summary(args.run_dir, args.commit, args.run, args.gl_tests)
    except (OSError, ValueError, KeyError) as error:
        print(f"harden_summary: {error}", file=sys.stderr)
        return 1
    OUTPUT.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
    print(f"wrote {OUTPUT.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
