#!/usr/bin/env python3
"""Turn a finished chip build into the data the figures and the 3D viewer draw.

Input is the ``final`` directory of a LibreLane run (artifact ``GDS_logs`` of the
gds workflow). Output goes to ``docs/silicon/``:

* ``floorplan.json``  every placed cell that is not fill, with the block it serves
* ``closeup.json``    the real polygons of one small window, as boxes
* ``layers/*.webp``   one grayscale picture of the whole die for each layer

Synthesis flattens the design, so a cell has no block name of its own. Registers
keep their net names. Each register is given its block from that name, and each
logic cell takes the block of the registers it feeds.

Needs ``klayout`` and ``Pillow``.
"""

from __future__ import annotations

import argparse
import json
import re
from collections import Counter
from collections.abc import Iterator
from dataclasses import dataclass
from pathlib import Path
from typing import TypeAlias

import klayout.db as kdb
import klayout.lay as klay
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "docs" / "silicon"
TOP = "tt_um_matthewk84_dual_pin_cpu"
OUTPUT_PINS = frozenset({"Y", "X", "Q", "Q_N", "L_LO", "L_HI"})
MAX_LOGIC_DEPTH = 200
AREA_TOLERANCE_UM2 = 50.0
TEXTURE_WIDTH = 2048
# Lower-left corner and size, in um, of the window drawn polygon by polygon.
CLOSEUP_UM = (575.0, 268.0, 36.0, 24.0)

Pins: TypeAlias = list[tuple[str, str]]
Front: TypeAlias = list[tuple[str, str]]

# GDS layer number of each drawn layer, bottom to top.
LAYERS: dict[str, int] = {
    "nwell": 31, "active": 1, "poly": 5, "contact": 6, "metal1": 8, "via1": 19,
    "metal2": 10, "via2": 29, "metal3": 30, "via3": 49, "metal4": 50,
}
TEXTURES = ("active", "poly", "metal1", "metal2", "metal3", "metal4")

BLOCKS: tuple[tuple[str, str], ...] = (
    ("lane0", "Lane 0"), ("lane1", "Lane 1"), ("crc", "CRC engines"),
    ("fifo", "Buffers and FIFOs"), ("host", "Host and shared"), ("sram", "Program SRAM"),
    ("other", "Clock and tie cells"),
)

# First match wins. {n} is the lane number.
LANE_RULES: tuple[tuple[str, str], ...] = (
    (r"u_core\.u_lane{n}\.(u_crc|crc_raw)", "crc"),
    (r"u_core\.(u_lane{n}\.|(pc|ins|pin_out|pin_oe|ts|tset|tclr|edge|halt|fault|tmo){n}\b)", "lane{n}"),
    (r"u_core\.(rx{n}_wdata)", "lane{n}"),
    (r"u_core\.(u_)?[tr]x{n}", "fifo"),
)
SHARED_RULES: tuple[tuple[str, str], ...] = (
    (r"u_core\.crc_(poly|init|xor|w|refin|refout)[01]\b", "crc"),
    (r"u_core\.(u_)?[tr]xbuf", "fifo"),
    (r"u_core\.status_byte\[6\]", "lane0"),
    (r"u_core\.status_byte\[7\]", "lane1"),
    (r"(u_core|s_|io_s)", "host"),
)


@dataclass(frozen=True)
class Placed:
    """One placed cell, lower-left corner in um."""

    name: str
    master: str
    x: float
    y: float


def register_block(net: str) -> str:
    """Block that owns a register, from the name of the net it drives."""
    plain = net.lstrip("\\")
    for lane in "01":
        for pattern, block in LANE_RULES:
            if re.match(pattern.replace("{n}", lane), plain):
                return block.replace("{n}", lane)
    for pattern, block in SHARED_RULES:
        if re.match(pattern, plain):
            return block
    raise SystemExit(f"no block rule for register net {net}")


def is_fill(master: str) -> bool:
    return "decap" in master or "_fill_" in master


def is_support(name: str, master: str) -> bool:
    """Clock tree, tie and antenna cells serve no single block."""
    support_master = re.search(r"tiehi|tielo|antenna", master) is not None
    return support_master or re.match(r"(clkbuf|clkload|delaybuf)", name) is not None


def read_placement(path: Path) -> list[Placed]:
    row = re.compile(r"\s*- (\S+) (\S+) .*?(?:PLACED|FIXED) \( (\d+) (\d+) \)")
    text = path.read_text(encoding="utf-8")
    section = text[text.index("\nCOMPONENTS"):text.index("\nEND COMPONENTS")]
    found = [row.match(line) for line in section.splitlines()]
    return [
        Placed(m[1].replace("\\", ""), m[2], int(m[3]) / 1000, int(m[4]) / 1000)
        for m in found if m is not None and not is_fill(m[2])
    ]


def read_netlist(path: Path) -> dict[str, tuple[str, Pins]]:
    """Instance name to (master, pin connections), fill cells left out."""
    cell = re.compile(r"\n\s*(sg13cmos5l_\w+|RM_\w+)\s+(\\\S+ |\w+)\s*\((.*?)\);", re.DOTALL)
    pin = re.compile(r"\.(\w+)\s*\(\s*(\{.*?\}|\\\S+ (?:\s*\[\d+\])?|[^()]*?)\s*\)", re.DOTALL)
    netlist: dict[str, tuple[str, Pins]] = {}
    for m in cell.finditer(path.read_text(encoding="utf-8")):
        if is_fill(m[1]):
            continue
        pins = [(p[1], p[2].strip()) for p in pin.finditer(m[3])]
        netlist[m[2].strip().lstrip("\\")] = (m[1], pins)
    return netlist


def macro_front(name: str, pins: Pins) -> Front:
    """A program address comes from its lane, and the rest of that memory from the host.

    Everything around a packet buffer memory belongs to the buffer.
    """
    if "u_imem" not in name:
        return [(net, "fifo") for _, value in pins for net in re.findall(r"[\w\\.\[\]]+", value)]
    lane = "lane0" if name.endswith("sram0") else "lane1"
    front: Front = []
    for pin, value in pins:
        block = lane if pin.startswith("A_ADDR") else "host"
        front += [(net, block) for net in re.findall(r"[\w\\.\[\]]+", value)]
    return front


def pin_front(net: str) -> Front:
    """Chip outputs: four protocol pins for each lane, and the status byte."""
    m = re.fullmatch(r"(uio_out|uio_oe|uo_out)\[(\d)\]", net)
    if m is None:
        return []
    if m[1] == "uo_out":
        return [(net, "host")]
    return [(net, "lane0" if int(m[2]) < 4 else "lane1")]


def first_front(netlist: dict[str, tuple[str, Pins]], owner: dict[str, str]) -> Front:
    front: Front = []
    for name, (master, pins) in netlist.items():
        if master.startswith("RM_"):
            front += macro_front(name, pins)
        elif name in owner:
            front += [(net, owner[name]) for pin, net in pins if pin == "D"]
        for pin, net in pins:
            if pin in OUTPUT_PINS:
                front += pin_front(net)
    return front


def assign_blocks(netlist: dict[str, tuple[str, Pins]]) -> dict[str, str]:
    """Walk back from the registers, one logic level at a time, by majority vote."""
    driver = {net: name for name, (_, pins) in netlist.items() for pin, net in pins if pin in OUTPUT_PINS}
    owner = {
        name: register_block(net)
        for name, (master, pins) in netlist.items() if "_dfrb" in master
        for pin, net in pins if pin == "Q"
    }
    front = first_front(netlist, owner)
    for _ in range(MAX_LOGIC_DEPTH):
        votes: dict[str, Counter[str]] = {}
        for net, block in front:
            name = driver.get(net)
            if name is not None and name not in owner:
                votes.setdefault(name, Counter())[block] += 1
        if not votes:
            return owner
        winners = {name: count.most_common(1)[0][0] for name, count in votes.items()}
        owner.update(winners)
        front = [(net, block) for name, block in winners.items()
                 for pin, net in netlist[name][1] if pin not in OUTPUT_PINS]
    raise SystemExit("logic is deeper than MAX_LOGIC_DEPTH")


def cell_block(cell: Placed, owner: dict[str, str]) -> str:
    if cell.master.startswith("RM_"):
        return "sram" if "u_imem" in cell.name else "fifo"
    if is_support(cell.name, cell.master):
        return "other"
    if cell.name not in owner:
        raise SystemExit(f"{cell.name} ({cell.master}) drives nothing the walk reached")
    return owner[cell.name]


def master_sizes(layout: kdb.Layout, masters: list[str]) -> list[tuple[float, float]]:
    """Width and height from the cell outline layer (macros: from their LEF size)."""
    outline = layout.layer(189, 4)
    sizes: list[tuple[float, float]] = []
    for master in masters:
        if master.startswith("RM_"):
            sizes.append((236.8, 118.78))
            continue
        box = layout.cell(master).dbbox(outline)
        sizes.append((round(box.width(), 2), round(box.height(), 2)))
    return sizes


def write_floorplan(final: Path, layout: kdb.Layout, harden: dict) -> None:
    cells = read_placement(final / "def" / f"{TOP}.def")
    owner = assign_blocks(read_netlist(final / "nl" / f"{TOP}.nl.v"))
    masters = sorted({cell.master for cell in cells})
    sizes = master_sizes(layout, masters)
    keys = [key for key, _ in BLOCKS]
    rows: list[int] = []
    area: dict[str, float] = dict.fromkeys(keys, 0.0)
    count: Counter[str] = Counter()
    for cell in cells:
        block = cell_block(cell, owner)
        index = masters.index(cell.master)
        rows += [round(cell.x * 100), round(cell.y * 100), index, keys.index(block)]
        area[block] += sizes[index][0] * sizes[index][1]
        count[block] += 1
    if abs(sum(area.values()) - harden["active_area_um2"]) > AREA_TOLERANCE_UM2:
        raise SystemExit(f"cell area {sum(area.values()):.0f} does not match docs/harden.json")
    payload = {
        "commit": harden["commit"], "run": harden["run"], "die_um": [1724.16, 710.64],
        "blocks": [{"key": k, "name": n, "cells": count[k], "area_um2": round(area[k])} for k, n in BLOCKS],
        "masters": [{"name": m, "w": w, "h": h} for m, (w, h) in zip(masters, sizes)],
        "cells_x100_y100_master_block": rows,
    }
    (OUT / "floorplan.json").write_text(json.dumps(payload, separators=(",", ":")) + "\n", encoding="utf-8")
    print("cells", len(cells), dict(area))


def window_boxes(layout: kdb.Layout, number: int, window: kdb.DBox) -> Iterator[list[int]]:
    """Merged polygons of one layer inside the window, cut into boxes, in nm."""
    index = layout.find_layer(number, 0)
    if index is None:
        return
    area = window.to_itype(layout.dbu)
    shapes = kdb.Region(layout.top_cell().begin_shapes_rec_touching(index, area))
    clipped = (shapes & kdb.Region(area)).merged()
    for piece in clipped.decompose_trapezoids_to_region(kdb.Polygon.TD_htrapezoids).each():
        box = piece.bbox()
        yield [box.left - area.left, box.bottom - area.bottom, box.width(), box.height()]


def write_closeup(layout: kdb.Layout) -> None:
    x, y, w, h = CLOSEUP_UM
    window = kdb.DBox(x, y, x + w, y + h)
    layers = {name: list(window_boxes(layout, number, window)) for name, number in LAYERS.items()}
    payload = {"origin_um": [x, y], "size_um": [w, h], "boxes_nm": layers}
    (OUT / "closeup.json").write_text(json.dumps(payload, separators=(",", ":")) + "\n", encoding="utf-8")
    print("close-up boxes", {name: len(boxes) for name, boxes in layers.items()})


def write_texture(gds: Path, name: str) -> None:
    """Draw one layer in white on black, twice the size, then shrink it."""
    view = klay.LayoutView()
    for key, value in (("background-color", "#000000"), ("grid-visible", "false"),
                       ("text-visible", "false"), ("cell-box-visible", "false")):
        view.set_config(key, value)
    view.load_layout(str(gds), True)
    view.max_hier()
    view.clear_layers()
    props = klay.LayerProperties()
    props.source = f"{LAYERS[name]}/0@1"
    props.fill_color = props.frame_color = 0xFFFFFF
    props.dither_pattern = 0
    view.insert_layer(view.end_layers(), props)
    die = kdb.DBox(0, 0, 1724.16, 710.64)
    width, height = TEXTURE_WIDTH * 2, round(TEXTURE_WIDTH * 2 * die.height() / die.width())
    big = OUT / "layers" / f"{name}.png"
    view.save_image_with_options(str(big), width, height, 0, 2, 0, die, False)
    with Image.open(big) as image:
        small = image.convert("L").resize((width // 2, height // 2), Image.Resampling.LANCZOS)
    small.save(OUT / "layers" / f"{name}.webp", quality=38, method=6)
    big.unlink()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("final", type=Path, help="LibreLane 'final' directory")
    final: Path = parser.parse_args().final
    harden = json.loads((ROOT / "docs" / "harden.json").read_text(encoding="utf-8"))
    (OUT / "layers").mkdir(parents=True, exist_ok=True)
    gds = final / "gds" / f"{TOP}.gds"
    layout = kdb.Layout()
    layout.read(str(gds))
    write_floorplan(final, layout, harden)
    write_closeup(layout)
    for name in TEXTURES:
        write_texture(gds, name)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
