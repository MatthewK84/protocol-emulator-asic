#!/usr/bin/env python3
# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""Merge raw benchmark files into JSON, CSV, and Markdown, and reject jitter."""

from __future__ import annotations

import argparse
import csv
import json
import re
import sys
from pathlib import Path

ORDER: tuple[str, ...] = (
    "tx", "tx_burst", "tx_host_load", "rx", "loopback", "cross_trigger",
    "pin_forward", "crc", "crc_errors", "crc_starved", "wire_format",
)
CSV_COLUMNS: tuple[str, ...] = (
    "workload", "frame", "start", "sfd", "crc_done", "trigger", "end", "delta",
)
STATS: tuple[str, ...] = ("latency", "period", "gap")


def percentile(values: list[int], pct: int) -> int:
    """Nearest-rank percentile, so the answer is always a measured sample."""
    rank: int = max(1, -(-len(values) * pct // 100))
    return sorted(values)[rank - 1]


def summary(values: list[int]) -> dict[str, int]:
    if not values:
        return {}
    return {
        "samples": len(values),
        "min": min(values),
        "median": percentile(values, 50),
        "p99": percentile(values, 99),
        "max": max(values),
        "jitter": max(values) - min(values),
    }


def clock_hz(info: Path) -> int:
    match = re.search(r"^\s*clock_hz:\s*(\d+)", info.read_text(encoding="utf-8"), re.MULTILINE)
    if match is None:
        raise ValueError(f"{info} has no clock_hz")
    return int(match.group(1))


def load_rows(raw_dir: Path, hz: int) -> tuple[int, list[dict]]:
    """Read every workload. A missing file or a mixed seed is an error."""
    rows: list[dict] = []
    seeds: set[int] = set()
    for name in ORDER:
        raw: dict = json.loads((raw_dir / f"raw_{name}.json").read_text(encoding="utf-8"))
        seeds.add(raw.pop("seed"))
        latency: dict[str, int] = summary([f["end"] - f["start"] for f in raw["frames"]])
        raw["latency"] = latency
        raw["max_ns"] = round(latency["max"] * 1e9 / hz, 1)
        raw["period"] = summary(raw.pop("periods"))
        raw["gap"] = summary(raw.pop("gaps"))
        rows.append(raw)
    if len(seeds) != 1:
        raise ValueError(f"raw files mix seeds {sorted(seeds)}")
    return seeds.pop(), rows


def spread(stats: dict[str, int]) -> str:
    if not stats:
        return "n/a"
    return str(stats["min"]) if stats["jitter"] == 0 else f"{stats['min']}..{stats['max']}"


def markdown(seed: int, rows: list[dict], hz: int) -> str:
    lines: list[str] = [
        f"Seed {seed}. Clock counts are simulation measurements. Nanoseconds convert "
        f"the maximum at the hardened clock, {hz / 1e6:.2f} MHz.",
        "",
        "| Workload | Kind | Measured path | Frames | Min | Median | p99 | Max | Jitter "
        "| Max ns | Frame period | Gap |",
        "| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |",
    ]
    for row in rows:
        lat: dict[str, int] = row["latency"]
        cells: list[str] = [f"`{row['name']}`", row["kind"], row["measures"]]
        cells += [str(lat[key]) for key in ("samples", "min", "median", "p99", "max", "jitter")]
        cells += [str(row["max_ns"]), spread(row["period"]), spread(row["gap"])]
        lines.append("| " + " | ".join(cells) + " |")
    lines += [""] + [f"- `{row['name']}`: {row['note']}." for row in rows if row["note"]]
    return "\n".join(lines) + "\n"


def write_csv(path: Path, rows: list[dict]) -> None:
    with path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.writer(handle)
        writer.writerow(CSV_COLUMNS)
        for row in rows:
            for index, frame in enumerate(row["frames"]):
                marks: list[int | None] = [frame[key] for key in CSV_COLUMNS[2:7]]
                writer.writerow([row["name"], index, *marks, frame["end"] - frame["start"]])


def unstable(rows: list[dict]) -> list[str]:
    return [
        f"{row['name']}.{key} {spread(row[key])}"
        for row in rows
        if row["deterministic"]
        for key in STATS
        if row[key] and row[key]["jitter"] != 0
    ]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--raw", type=Path, required=True)
    parser.add_argument("--info", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    hz: int = clock_hz(args.info)
    seed, rows = load_rows(args.raw, hz)
    doc: dict = {"seed": seed, "clock_hz": hz, "workloads": rows}
    (args.out / "bench.json").write_text(json.dumps(doc, indent=1) + "\n", encoding="utf-8")
    write_csv(args.out / "bench.csv", rows)
    text: str = markdown(seed, rows, hz)
    (args.out / "bench.md").write_text(text, encoding="utf-8")
    print(text)
    jitter: list[str] = unstable(rows)
    if jitter:
        print(f"FAIL: jitter in deterministic workloads: {jitter}", file=sys.stderr)
        return 1
    print("PASS: zero jitter in every deterministic workload")
    return 0


if __name__ == "__main__":
    sys.exit(main())
