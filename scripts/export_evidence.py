#!/usr/bin/env python3
# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""Turn the recorded pins into site/data/evidence.json for the website.

Run it after `cd test && make`. The website shows these recordings, not drawings of them.
`--check` fails if the committed file is not what the current recordings give.
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
from itertools import pairwise
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / "test"), str(ROOT / "scripts")]

from library.orders import FIELDS, RECORDED_ORDERS, Order
from library.specs import SPECS, DecodeSpec
from sigrok_check import CLOCK_HZ, TRACES, command, text_of

OUT = ROOT / "site" / "data" / "evidence.json"
GUARD_PINS = ((1, "In"), (0, "Out"))
BIT_CLOCKS = 6

Json = dict[str, object]


def edges(samples: bytes, bit: int, divider: int) -> Json:
    """First level, then the clock of every change."""
    levels = [value >> bit & 1 for value in samples]
    moves = [i * divider for i, (a, b) in enumerate(pairwise(levels), 1) if a != b]
    return {"first": levels[0], "moves": moves}


def readings(trace: Path, spec: DecodeSpec) -> list[Json]:
    """What sigrok reads, with the clocks where each reading starts and ends."""
    done = subprocess.run([*command(trace, spec), "--protocol-decoder-samplenum"],
                          check=True, capture_output=True, text=True, timeout=300)
    found: list[Json] = []
    for line in done.stdout.splitlines():
        span, _, rest = line.partition(" ")
        start, end = (int(part) * spec.divider for part in span.split("-"))
        found.append({"from": start, "to": end, "text": text_of(rest)})
    return found


def recording(name: str, folder: Path, spec: DecodeSpec) -> Json:
    path = folder / f"{name}.bin"
    samples = path.read_bytes()
    return {
        "clocks": len(samples) * spec.divider,
        "wires": [{"name": label, **edges(samples, bit, spec.divider)} for bit, label in spec.pins],
        "sigrok": readings(path, spec),
    }


def protocol(spec: DecodeSpec, folder: Path) -> Json:
    good = recording(spec.name, folder, spec)
    bad = recording(f"{spec.name}.fault", folder, spec)
    return {
        "name": spec.name,
        "title": spec.title,
        "decoder": spec.decoders.split(":", 1)[0],
        "expect": list(spec.expect),
        "mistake": {"line": spec.fault[0].split(";")[0].strip(), "becomes": spec.fault[1]},
        "good": good,
        "bad": bad,
    }


def guarded_order(name: str, order: Order, folder: Path) -> Json:
    samples = (folder / f"frame_guard.{name}.bin").read_bytes()
    wires = [{"name": label, **edges(samples, bit, 1)} for bit, label in GUARD_PINS]
    moves = wires[0]["moves"]
    assert isinstance(moves, list)
    return {
        "name": name,
        "quantity": order.quantity,
        "price": order.price,
        "clocks": len(samples),
        "first_edge": moves[0],
        "wires": wires,
    }


def evidence(folder: Path) -> Json:
    guard = json.loads((folder.parent / "frame_guard.json").read_text(encoding="utf-8"))
    return {
        "clock_hz": CLOCK_HZ,
        "protocols": [protocol(spec, folder) for spec in SPECS],
        "frame_guard": {
            **guard,
            "bit_clocks": BIT_CLOCKS,
            "fields": [{"name": name, "bits": bits} for name, bits in FIELDS],
            "orders": [guarded_order(name, order, folder) for name, order in RECORDED_ORDERS],
        },
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--traces", type=Path, default=TRACES)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    try:
        text = json.dumps(evidence(args.traces), separators=(",", ":")) + "\n"
        if not args.check:
            OUT.write_text(text, encoding="utf-8")
            print(f"wrote {OUT.relative_to(ROOT)}, {len(text)} bytes")
            return 0
        current = OUT.read_text(encoding="utf-8")
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    if current != text:
        print(f"error: {OUT.relative_to(ROOT)} is stale. Run {Path(__file__).name}.", file=sys.stderr)
        return 1
    print(f"{OUT.relative_to(ROOT)} is current")
    return 0


if __name__ == "__main__":
    sys.exit(main())
