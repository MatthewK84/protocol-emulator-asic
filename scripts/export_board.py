#!/usr/bin/env python3
# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""Turn the recording from the real board into site/data/board.json for the website.

`--check` fails if the committed file is not what the recording gives.
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
from pathlib import Path

ROOT: Path = Path(__file__).resolve().parents[1]
BOARD: Path = ROOT / "fpga" / "zybo-z7-20"
sys.path[:0] = [str(ROOT / "scripts"), str(BOARD)]

from decode_capture import (
    CODEC_DECODER,
    CODEC_KINDS,
    Recording,
    annotations,
    codec_lines,
    held_by_codec,
    load,
)
from export_evidence import Json, edges

OUT: Path = ROOT / "site" / "data" / "board.json"


def codec_recording(recording: Recording) -> Json:
    held: bytes = held_by_codec(recording)
    return {
        "clocks": len(recording.pins),
        "wires": [
            {"name": "SCL", **edges(recording.pins, 0, 1)},
            {"name": "SDA", **edges(recording.pins, 1, 1)},
            {"name": "Codec pulls", **edges(held, 0, 1)},
        ],
        "sigrok": [{"from": start, "to": end, "text": text}
                   for start, end, text in annotations(recording.pins, CODEC_DECODER, CODEC_KINDS)],
        "expect": list(codec_lines()),
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    check: bool = parser.parse_args().check
    try:
        text: str = json.dumps(codec_recording(load(BOARD / "results" / "codec.csv")), separators=(",", ":")) + "\n"
        if not check:
            OUT.write_text(text, encoding="utf-8")
        current: str = OUT.read_text(encoding="utf-8")
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    if current != text:
        print(f"error: {OUT.relative_to(ROOT)} is stale. Run {Path(__file__).name}.", file=sys.stderr)
        return 1
    print(f"{OUT.relative_to(ROOT)} is current, {len(text)} bytes")
    return 0


if __name__ == "__main__":
    sys.exit(main())
