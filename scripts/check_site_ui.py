#!/usr/bin/env python3
"""Scan site/ for operator-grade UI banned patterns."""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SITE = ROOT / "site"

BANNED = [
    (re.compile(r"gradient", re.I), "gradient"),
    (re.compile(r"backdrop-blur", re.I), "backdrop-blur"),
    (re.compile(r"rounded-(md|lg|xl|2xl|3xl)"), "rounded-*"),
    (re.compile(r"shadow-(md|lg|xl|2xl)"), "shadow-*"),
    (re.compile(r"indigo|violet|purple", re.I), "indigo/violet/purple"),
    (re.compile(r"[\U0001F300-\U0001FAFF]"), "emoji"),
]

HEX = re.compile(r"#[0-9A-Fa-f]{3,8}\b")
RGB = re.compile(r"\brgba?\(")


def main() -> int:
    hits: list[str] = []
    for path in sorted(SITE.rglob("*")):
        if not path.is_file():
            continue
        if path.suffix.lower() not in {".css", ".html", ".js", ".json", ".svg"}:
            continue
        text = path.read_text(encoding="utf-8")
        rel = path.relative_to(ROOT)
        for cre, name in BANNED:
            if cre.search(text):
                hits.append(f"{rel}: {name}")
        # recorded values such as an LED color are data, not styling
        if path.name not in {"tokens.css", "evidence.json"}:
            if HEX.search(text):
                hits.append(f"{rel}: hardcoded hex")
            if RGB.search(text):
                hits.append(f"{rel}: hardcoded rgb")
    if hits:
        print("banned-pattern scan failed:")
        for hit in hits:
            print(" ", hit)
        return 1
    print("banned-pattern scan passed: 0 hits")
    return 0


if __name__ == "__main__":
    sys.exit(main())
