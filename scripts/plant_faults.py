#!/usr/bin/env python3
# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""Assemble the library programs and their planted-mistake copies, or check they are current."""

from __future__ import annotations

import argparse
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "test"))

from library.specs import SPECS, DecodeSpec

TOOL = ROOT / "toolchain" / "target" / "release" / "pe-toolchain"
PROGRAMS = ROOT / "programs"
FAULTS = ROOT / "test" / "faults"


def assemble(source: str, work: Path) -> str:
    """Return the hex image of an assembly source."""
    text, image = work / "in.s", work / "out.hex"
    text.write_text(source, encoding="utf-8")
    subprocess.run([str(TOOL), "assemble", str(text), "-o", str(image)], check=True, capture_output=True)
    return image.read_text(encoding="utf-8")


def with_fault(spec: DecodeSpec, source: str) -> str:
    """Replace the one line that `spec.fault` names."""
    good, bad = spec.fault
    lines = source.splitlines()
    places = [i for i, line in enumerate(lines) if line.strip() == good]
    if len(places) != 1:
        raise ValueError(f"{spec.name}: '{good}' must be one line, found {len(places)}")
    lines[places[0]] = f"    {bad}"
    return "\n".join(lines) + "\n"


def images(work: Path) -> dict[Path, str]:
    """Every hex file this script owns, and what it should hold."""
    wanted: dict[Path, str] = {}
    for spec in SPECS:
        source = (PROGRAMS / f"{spec.name}.s").read_text(encoding="utf-8")
        wanted[PROGRAMS / f"{spec.name}.hex"] = assemble(source, work)
        wanted[FAULTS / f"{spec.name}.hex"] = assemble(with_fault(spec, source), work)
    return wanted


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="fail if a file is out of date")
    args = parser.parse_args()
    try:
        with tempfile.TemporaryDirectory() as folder:
            wanted = images(Path(folder))
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    stale = [p for p, text in wanted.items() if not p.exists() or p.read_text(encoding="utf-8") != text]
    if args.check:
        for path in stale:
            print(f"out of date: {path.relative_to(ROOT)}", file=sys.stderr)
        return 1 if stale else 0
    FAULTS.mkdir(exist_ok=True)
    for path in stale:
        path.write_text(wanted[path], encoding="utf-8")
        print(f"wrote {path.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
