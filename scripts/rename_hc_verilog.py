#!/usr/bin/env python3
"""Prefix Hardcaml-emitted Verilog modules with hc_ so they can share a sim with src/."""

from __future__ import annotations

import argparse
import os
import re
import sys

MODULES = [
    "tt_um_matthewk84_dual_pin_cpu_dbg",
    "tt_um_matthewk84_dual_pin_cpu",
    "pe_core_dbg",
    "pe_core",
    "pe_lane",
    "host_loader",
    "pe_imem",
    "pe_fifo",
    "pe_pktbuf",
    "pe_watchdog",
    "pe_latmon",
    "pe_trig",
    "pe_crc",
    "pe_edge_sync",
    "pe_decode",
    "pe_alu",
    "pe_regfile",
    "pe_sync2",
]


def rename_text(text: str) -> str:
    for name in MODULES:
        text = re.sub(rf"\b{name}\b", "hc_" + name, text)
    return text


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("src_dir")
    parser.add_argument("dst_dir")
    args = parser.parse_args()
    os.makedirs(args.dst_dir, exist_ok=True)
    names = [n for n in os.listdir(args.src_dir) if n.endswith(".v")]
    if not names:
        print(f"no Verilog in {args.src_dir}", file=sys.stderr)
        return 1
    for name in names:
        src = os.path.join(args.src_dir, name)
        dst_name = name if name.startswith("hc_") else "hc_" + name
        with open(src, "r", encoding="utf-8") as fh:
            body = rename_text(fh.read())
        with open(os.path.join(args.dst_dir, dst_name), "w", encoding="utf-8") as fh:
            fh.write(body)
    return 0


if __name__ == "__main__":
    sys.exit(main())
