#!/usr/bin/env python3
"""Write a simplified copy of the chip layout that a phone browser can open.

The Tiny Tapeout viewer draws every polygon, and the full chip needs more memory
than a phone gives one page. This copy leaves out what a small screen cannot show:

* the insides of the SRAM macros, except their Metal4
* the fill and decoupling cells

It is for viewing only. The files sent for manufacturing are never touched.

Needs ``klayout``.
"""

from __future__ import annotations

import argparse
from pathlib import Path

import klayout.db as kdb

SRAM_PREFIX = "RM_IHPSG13_"
FILL_MARKS = ("_fill_", "_decap_")
METAL4 = (50, 0)


def hollow_srams(layout: kdb.Layout) -> int:
    """Keep only the Metal4 of each SRAM macro. Returns how many kinds were found."""
    metal4 = layout.layer(*METAL4)
    macros = [
        inst.cell for inst in layout.top_cell().each_inst()
        if inst.cell.name.startswith(SRAM_PREFIX)
    ]
    kinds = {cell.name: cell for cell in macros}
    for cell in kinds.values():
        shapes = kdb.Region(cell.begin_shapes_rec(metal4)).merged()
        cell.clear()
        cell.shapes(metal4).insert(shapes)
    return len(kinds)


def drop_fill(layout: kdb.Layout) -> int:
    """Remove fill and decoupling cells from the top cell. Returns how many."""
    fill = [
        inst for inst in layout.top_cell().each_inst()
        if any(mark in inst.cell.name for mark in FILL_MARKS)
    ]
    for inst in fill:
        inst.delete()
    return len(fill)


def drop_unused(layout: kdb.Layout, top: kdb.Cell) -> None:
    """Delete every cell the top cell no longer uses."""
    used = {top.cell_index(), *top.called_cells()}
    layout.delete_cells([c.cell_index() for c in layout.each_cell() if c.cell_index() not in used])


def write_light(source: Path, target: Path) -> None:
    layout = kdb.Layout()
    layout.read(str(source))
    top = layout.top_cell()
    srams = hollow_srams(layout) if top is not None else 0
    if top is None or srams == 0:
        raise SystemExit(f"{source}: expected one top cell that holds SRAM macros")
    # Fill goes second: emptying the macros leaves unused cells, so top_cell() needs them gone.
    drop_unused(layout, top)
    fill = drop_fill(layout)
    if fill == 0:
        raise SystemExit(f"{source}: no fill cells found, so the cell names have changed")
    drop_unused(layout, top)
    options = kdb.SaveLayoutOptions()
    options.format = "OASIS"
    layout.write(str(target), options)
    print(f"wrote {target}: {srams} kind of SRAM emptied, {fill} fill cells removed")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="full layout, .oas or .gds")
    parser.add_argument("target", type=Path, help="simplified .oas to write")
    args = parser.parse_args()
    write_light(args.source, args.target)


if __name__ == "__main__":
    main()
