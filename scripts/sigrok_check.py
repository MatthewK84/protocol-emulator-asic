#!/usr/bin/env python3
# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""Let sigrok read the recorded pins. It shares no code with this repository.

For each protocol the good recording must decode to exactly what was sent, and the
recording of the program with one planted mistake must not.
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "test"))

from library.specs import SPECS, DecodeSpec

CLOCK_HZ = 60_000_000
TRACES = ROOT / "test" / "output" / "traces"


def command(trace: Path, spec: DecodeSpec) -> list[str]:
    rate = CLOCK_HZ // spec.divider
    return [
        "sigrok-cli", "-I", f"binary:numchannels=8:samplerate={rate}", "-i", str(trace),
        "-P", spec.decoders, "-A", spec.annotations,
    ]


def text_of(line: str) -> str:
    """The reading in a line such as `uart-1: A6`."""
    return line.split(": ", 1)[1].strip()


def decode(trace: Path, spec: DecodeSpec) -> tuple[str, ...]:
    """Run sigrok-cli on one recording and return its annotations in order."""
    done = subprocess.run(command(trace, spec), check=True, capture_output=True, text=True, timeout=300)
    return tuple(text_of(line) for line in done.stdout.splitlines() if ": " in line)


def judge(spec: DecodeSpec, folder: Path) -> dict[str, object]:
    good = decode(folder / f"{spec.name}.bin", spec)
    bad = decode(folder / f"{spec.name}.fault.bin", spec)
    return {
        "name": spec.name,
        "title": spec.title,
        "decoder": spec.decoders.split(":", 1)[0],
        "read_back": good == spec.expect,
        "mistake_refused": bad != spec.expect,
        "sigrok": list(good),
        "sigrok_with_mistake": list(bad),
        "mistake": {"line": spec.fault[0].split(";")[0].strip(), "becomes": spec.fault[1]},
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--traces", type=Path, default=TRACES)
    parser.add_argument("--json", type=Path, help="write the results here")
    parser.add_argument("--recorded", action="store_true", help="leave out programs that were not run")
    args = parser.parse_args()
    chosen = [s for s in SPECS if not args.recorded or (args.traces / f"{s.name}.fault.bin").exists()]
    try:
        results = [judge(spec, args.traces) for spec in chosen]
    except (OSError, subprocess.SubprocessError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    failed = 0
    for result in results:
        passed = bool(result["read_back"] and result["mistake_refused"])
        failed += not passed
        print(f"{'PASS' if passed else 'FAIL'} {result['name']}: read back {result['read_back']}, "
              f"mistake refused {result['mistake_refused']}")
        if not result["read_back"]:
            print(f"  sigrok: {result['sigrok']}")
    if args.json:
        args.json.write_text(json.dumps(results, indent=2) + "\n", encoding="utf-8")
    print(f"{len(results) - failed} of {len(results)} pass")
    if len(chosen) < len(SPECS):
        print(f"not recorded: {', '.join(s.name for s in SPECS if s not in chosen)}")
    return 1 if failed or not results else 0


if __name__ == "__main__":
    sys.exit(main())
