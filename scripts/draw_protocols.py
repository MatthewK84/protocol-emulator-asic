#!/usr/bin/env python3
# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""Pick protocols with a public random number. docs/random-draw.md has the rules."""

from __future__ import annotations

import argparse
import hashlib
import json
import sys
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
POOL_FILE = ROOT / "docs" / "random-draw-pool.txt"
BEACON = "https://api.drand.sh/public/"
DRAW_ROUND = 6771446  # published 2026-12-29 20:00:00 UTC
COUNT = 5


def read_pool(path: Path) -> tuple[str, ...]:
    """One name per line; `#` starts a comment."""
    lines = path.read_text(encoding="utf-8").splitlines()
    names = tuple(line.split("#", 1)[0].strip() for line in lines)
    return tuple(name for name in names if name)


def draw(pool: tuple[str, ...], randomness: str, count: int) -> tuple[str, ...]:
    """Order the pool by SHA-256 of `randomness:name` and take the first `count`."""
    if len(set(pool)) != len(pool) or count > len(pool):
        raise ValueError("the pool must have no repeats and at least `count` names")
    ranked = sorted(pool, key=lambda name: hashlib.sha256(f"{randomness}:{name}".encode()).hexdigest())
    return tuple(ranked[:count])


def fetch_randomness(round_number: int) -> str:
    """Read one drand round and check that its value is the hash of its signature."""
    with urllib.request.urlopen(f"{BEACON}{round_number}", timeout=30) as reply:
        beacon = json.load(reply)
    if beacon["round"] != round_number:
        raise ValueError(f"asked for round {round_number}, got {beacon['round']}")
    if hashlib.sha256(bytes.fromhex(beacon["signature"])).hexdigest() != beacon["randomness"]:
        raise ValueError("the randomness is not the hash of the signature")
    return str(beacon["randomness"])


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--randomness", help="use this value instead of asking the beacon")
    args = parser.parse_args()
    try:
        randomness = args.randomness or fetch_randomness(DRAW_ROUND)
        picked = draw(read_pool(POOL_FILE), randomness, COUNT)
    except (OSError, ValueError, KeyError, urllib.error.URLError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    print(f"round {DRAW_ROUND}\nrandomness {randomness}")
    print("\n".join(picked))
    return 0


if __name__ == "__main__":
    sys.exit(main())
