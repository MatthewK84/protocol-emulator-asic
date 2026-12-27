#!/usr/bin/env python3
"""Generate high-DPI documentation PNGs for Dual-Engine Pin CPU v2.

All numeric labels come from repository sources or docs/harden.json, which
scripts/harden_summary.py writes from a LibreLane run. Palette constants match site/styles/tokens.css.
"""

from __future__ import annotations

import argparse
import io
import json
import os
import sys
import urllib.request
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[1]
OUT_DIR = ROOT / "docs" / "images"
GDS_URL = "https://matthewk84.github.io/protocol-emulator-asic/gds_render.png"

# Shared palette (keep in lockstep with site/styles/tokens.css).
BG_APP = (0x0B, 0x0E, 0x12)
BG_PANEL = (0x11, 0x16, 0x1C)
BG_RAISED = (0x17, 0x1D, 0x25)
BORDER = (0x2D, 0x36, 0x43)
BORDER_STRONG = (0x3D, 0x47, 0x57)
TEXT = (0xE3, 0xE7, 0xED)
TEXT_SEC = (0xA1, 0xAA, 0xB8)
TEXT_MUTED = (0x89, 0x92, 0xA0)
ACCENT = (0x4C, 0x90, 0xF0)
OK = (0x32, 0xA4, 0x67)
CAUTION = (0xE3, 0xA0, 0x08)
CRITICAL = (0xEA, 0x69, 0x6D)
CAT1 = (0x6C, 0xA6, 0xE8)
CAT2 = (0x5A, 0xA9, 0xE6)
CAT3 = (0x4F, 0xB3, 0xA9)
CAT4 = (0xC9, 0x8A, 0x5A)
CAT5 = (0x7C, 0x93, 0xB0)
CAT6 = (0x8A, 0x93, 0x9F)

DIE_W_UM = 1724.16
DIE_H_UM = 710.64
SRAM_W_UM = 236.8
SRAM_H_UM = 118.78
SRAM0 = (3.36, 3.78)
SRAM1 = (250.64, 3.78)

FONT_REG = "/usr/share/fonts/opentype/inter/Inter-Regular.otf"
FONT_MED = "/usr/share/fonts/opentype/inter/Inter-Medium.otf"
FONT_BOLD = "/usr/share/fonts/opentype/inter/Inter-Bold.otf"
FONT_MONO = "/usr/share/fonts/truetype/jetbrains-mono/JetBrainsMono-Regular.ttf"
FONT_MONO_B = "/usr/share/fonts/truetype/jetbrains-mono/JetBrainsMono-Bold.ttf"


HARDEN: dict = json.loads((ROOT / "docs" / "harden.json").read_text(encoding="utf-8"))
PERIOD_NS: float = HARDEN["clock_period_ns"]
CLOCK_LABEL = f"{PERIOD_NS:.2f} ns / {1000 / PERIOD_NS:.0f} MHz"


def cell_area(name: str) -> float:
    for row in HARDEN["cells"]:
        if row["type"] == name:
            return row["area_um2"]
    raise SystemExit(f"docs/harden.json has no cell type {name}")


def duration(cycles: int) -> str:
    ns = cycles * PERIOD_NS
    return f"{ns:.0f} ns" if ns < 1000 else f"{ns / 1000:.2f} us"


def font(path: str, size: int) -> ImageFont.FreeTypeFont:
    fallback = "/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf"
    use = path if os.path.exists(path) else fallback
    return ImageFont.truetype(use, size)


def new_canvas(w: int, h: int) -> tuple[Image.Image, ImageDraw.ImageDraw]:
    im = Image.new("RGB", (w, h), BG_APP)
    return im, ImageDraw.Draw(im)


def panel(draw: ImageDraw.ImageDraw, box, fill=BG_PANEL) -> None:
    draw.rectangle(box, fill=fill, outline=BORDER, width=1)


def text(draw, xy, s, fnt, fill=TEXT, anchor="lt") -> None:
    draw.text(xy, s, font=fnt, fill=fill, anchor=anchor)


def save_png(im: Image.Image, path: Path, max_bytes: int = 1_200_000) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    im = im.convert("RGB")
    buf = io.BytesIO()
    im.save(buf, format="PNG", optimize=True, compress_level=9)
    data = buf.getvalue()
    if len(data) > max_bytes:
        pal = im.quantize(colors=256, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
        buf = io.BytesIO()
        pal.save(buf, format="PNG", optimize=True, compress_level=9)
        data = buf.getvalue()
        if len(data) <= max_bytes:
            path.write_bytes(data)
            print(f"wrote {path}  {im.size[0]}x{im.size[1]}  {len(data)} bytes  palette")
            return
        scale = 0.94
        while len(data) > max_bytes and scale > 0.75:
            nw = max(1280, int(im.width * scale))
            nh = int(im.height * nw / im.width)
            smaller = im.resize((nw, nh), Image.Resampling.LANCZOS)
            pal = smaller.quantize(colors=256, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
            buf = io.BytesIO()
            pal.save(buf, format="PNG", optimize=True, compress_level=9)
            data = buf.getvalue()
            im = smaller
            scale -= 0.04
    path.write_bytes(data)
    print(f"wrote {path}  {im.size[0]}x{im.size[1]}  {len(data)} bytes")
    if len(data) > max_bytes:
        raise SystemExit(f"{path} exceeds {max_bytes} bytes")


def load_gds_render(explicit: Path | None) -> tuple[Image.Image, str]:
    Image.MAX_IMAGE_PIXELS = None
    candidates: list[tuple[Path, str]] = []
    if explicit:
        candidates.append((explicit, f"--gds-render {explicit}"))
    cached = Path("/tmp/gds_fetch/gds_render.png")
    if cached.exists():
        candidates.append((cached, "cached public gds_render.png"))
    preview = ROOT / "images" / "gds_render.png"
    if preview.exists():
        candidates.append((preview, "images/gds_render.png"))
    for path, label in candidates:
        try:
            im = Image.open(path).convert("RGB")
            return im, f"{label} ({im.size[0]}x{im.size[1]})"
        except OSError:
            continue

    dest = Path("/tmp/gds_fetch/gds_render.png")
    dest.parent.mkdir(parents=True, exist_ok=True)
    try:
        urllib.request.urlretrieve(GDS_URL, dest)
        im = Image.open(dest).convert("RGB")
        return im, f"downloaded {GDS_URL} ({im.size[0]}x{im.size[1]})"
    except OSError as exc:
        raise SystemExit(f"unable to load gds_render.png: {exc}") from exc


def um_to_px(x_um: float, y_um: float, die_box: tuple[int, int, int, int]) -> tuple[int, int]:
    x0, y0, x1, y1 = die_box
    px = x0 + (x_um / DIE_W_UM) * (x1 - x0)
    py = y1 - (y_um / DIE_H_UM) * (y1 - y0)
    return int(round(px)), int(round(py))


def fit_die(src: Image.Image, max_w: int) -> Image.Image:
    h = int(round(src.height * max_w / src.width))
    return src.resize((max_w, h), Image.Resampling.LANCZOS)


def make_die_clean(src: Image.Image) -> Image.Image:
    die = fit_die(src, 1420)
    pad = 28
    title_h = 72
    w = die.width + pad * 2
    h = die.height + pad * 2 + title_h
    im, draw = new_canvas(w, h)
    text(draw, (pad, 22), "IHP 130 nm CMOS5L die render", font(FONT_BOLD, 28), TEXT)
    text(
        draw,
        (pad, 52),
        f"tt_um_matthewk84_dual_pin_cpu   8x4 tiles   1724.16 x 710.64 um   commit {HARDEN['commit'][:7]}",
        font(FONT_REG, 16),
        TEXT_SEC,
    )
    panel(draw, (pad - 1, title_h + pad - 1, pad + die.width, title_h + pad + die.height))
    im.paste(die, (pad, title_h + pad))
    return im


def wrap_text(draw, s: str, fnt, max_w: int) -> list[str]:
    words = s.split()
    lines: list[str] = []
    cur = ""
    for word in words:
        trial = word if not cur else f"{cur} {word}"
        if draw.textbbox((0, 0), trial, font=fnt)[2] <= max_w:
            cur = trial
        else:
            if cur:
                lines.append(cur)
            cur = word
    if cur:
        lines.append(cur)
    return lines or [s]


def callout_label(draw, xy, label, fnt, color=ACCENT) -> tuple[int, int, int, int]:
    bbox = draw.textbbox((0, 0), label, font=fnt)
    tw, th = bbox[2] - bbox[0], bbox[3] - bbox[1]
    pad_x, pad_y = 8, 5
    lx, ly = xy
    box = (lx, ly, lx + tw + pad_x * 2, ly + th + pad_y * 2)
    draw.rectangle(box, fill=BG_RAISED, outline=color, width=1)
    draw.text((lx + pad_x, ly + pad_y), label, font=fnt, fill=TEXT)
    return box


def make_die_annotated(src: Image.Image) -> Image.Image:
    die = fit_die(src, 1120)
    left = 36
    top = 96
    legend_w = 460
    caption_h = 92
    w = left + die.width + 24 + legend_w + 28
    h = top + die.height + caption_h + 28
    im, draw = new_canvas(w, h)
    text(draw, (36, 22), "Annotated floorplan  |  Dual-Engine Pin CPU v2", font(FONT_BOLD, 28), TEXT)
    text(
        draw,
        (36, 56),
        "SRAM boxes use src/config.json origins. Die box is the hardened outline.",
        font(FONT_REG, 16),
        TEXT_SEC,
    )
    die_box = (left, top, left + die.width, top + die.height)
    panel(draw, (die_box[0] - 1, die_box[1] - 1, die_box[2], die_box[3]))
    im.paste(die, (left, top))

    sram_boxes = []
    for origin, name in ((SRAM0, "sram0"), (SRAM1, "sram1")):
        x0, y0 = um_to_px(origin[0], origin[1] + SRAM_H_UM, die_box)
        x1, y1 = um_to_px(origin[0] + SRAM_W_UM, origin[1], die_box)
        draw.rectangle((x0, y0, x1, y1), outline=CAT4, width=3)
        sram_boxes.append((x0, y0, x1, y1, name))

    logic_pt = um_to_px(260, 420, die_box)
    fill_pt = um_to_px(1300, 360, die_box)
    sram_mid = (
        (sram_boxes[0][0] + sram_boxes[1][2]) // 2,
        (sram_boxes[0][1] + sram_boxes[0][3]) // 2,
    )

    f_lab = font(FONT_BOLD, 15)
    logic_box = callout_label(draw, (left + 16, top + 16), "Active logic cloud", f_lab, CAT3)
    fill_box = callout_label(draw, (left + die.width - 250, top + 16), "Fill / routing headroom", f_lab, CAT1)
    draw.line(((logic_box[0] + logic_box[2]) // 2, logic_box[3], logic_pt[0], logic_pt[1]), fill=CAT3, width=2)
    draw.ellipse((logic_pt[0] - 4, logic_pt[1] - 4, logic_pt[0] + 4, logic_pt[1] + 4), fill=CAT3)
    draw.line(((fill_box[0] + fill_box[2]) // 2, fill_box[3], fill_pt[0], fill_pt[1]), fill=CAT1, width=2)
    draw.ellipse((fill_pt[0] - 4, fill_pt[1] - 4, fill_pt[0] + 4, fill_pt[1] + 4), fill=CAT1)

    cap_y = top + die.height + 12
    sram_lab = callout_label(draw, (left, cap_y), "2x RM_IHPSG13_1P_256x16_c2_bm_bist   56,254 um^2", f_lab, CAT4)
    draw.line(((sram_lab[0] + sram_lab[2]) // 2, sram_lab[1], sram_mid[0], sram_mid[1]), fill=CAT4, width=2)
    draw.ellipse((sram_mid[0] - 4, sram_mid[1] - 4, sram_mid[0] + 4, sram_mid[1] + 4), fill=CAT4)
    text(
        draw,
        (left, cap_y + 48),
        "sram0 at 3.36, 3.78 um FS    sram1 at 250.64, 3.78 um FS    macro 236.8 x 118.78 um",
        font(FONT_MONO, 14),
        TEXT_SEC,
    )

    lx = left + die.width + 24
    panel(draw, (lx, top, lx + legend_w, top + die.height + caption_h))
    y = top + 18
    text(draw, (lx + 16, y), "Verified geometry", font(FONT_BOLD, 20), TEXT)
    y += 36
    rows = [
        ("Die", "1724.16 x 710.64 um"),
        ("Tiles", "8x4  (32 tiles)"),
        ("Die area", "1,225,257 um^2"),
        ("Core area", "1,208,173 um^2"),
        ("SRAM macros", "2 x 256x16"),
        ("SRAM area", "56,254 um^2"),
        ("sram0 origin", "3.36, 3.78 um FS"),
        ("sram1 origin", "250.64, 3.78 um FS"),
        ("Fill cells", f"{cell_area('Fill cells'):,.0f} um^2 ({100 - HARDEN['active_pct']:.1f}%)"),
        ("Active non-fill", f"{HARDEN['active_area_um2']:,.0f} um^2 ({HARDEN['active_pct']:.1f}%)"),
        ("Clock", CLOCK_LABEL),
        ("Right half", "open fill headroom"),
    ]
    for k, v in rows:
        text(draw, (lx + 16, y), k, font(FONT_REG, 15), TEXT_MUTED)
        text(draw, (lx + 176, y), v, font(FONT_MONO, 15), TEXT)
        y += 28
    y += 10
    text(draw, (lx + 16, y), "Logic sits above the macros on the left.", font(FONT_REG, 14), TEXT_SEC)
    y += 22
    text(draw, (lx + 16, y), "The right half is mostly fill.", font(FONT_REG, 14), TEXT_SEC)
    return im


def box(draw, xy, wh, title, lines, accent=ACCENT) -> None:
    x, y = xy
    w, h = wh
    draw.rectangle((x, y, x + w, y + h), fill=BG_RAISED, outline=BORDER_STRONG, width=1)
    draw.rectangle((x, y, x + 4, y + h), fill=accent)
    text(draw, (x + 14, y + 10), title, font(FONT_BOLD, 16), TEXT)
    yy = y + 34
    for line in lines:
        text(draw, (x + 14, yy), line, font(FONT_REG, 13), TEXT_SEC)
        yy += 18


def arrow(draw, a, b, color=ACCENT) -> None:
    draw.line((a, b), fill=color, width=2)
    x1, y1 = a
    x2, y2 = b
    if abs(x2 - x1) >= abs(y2 - y1):
        direction = 1 if x2 > x1 else -1
        draw.polygon([(x2, y2), (x2 - 8 * direction, y2 - 5), (x2 - 8 * direction, y2 + 5)], fill=color)
    else:
        direction = 1 if y2 > y1 else -1
        draw.polygon([(x2, y2), (x2 - 5, y2 - 8 * direction), (x2 + 5, y2 - 8 * direction)], fill=color)


def make_architecture() -> Image.Image:
    w, h = 1560, 920
    im, draw = new_canvas(w, h)
    text(draw, (32, 22), "Dual-Engine Pin CPU v2 architecture", font(FONT_BOLD, 28), TEXT)
    text(
        draw,
        (32, 56),
        "Derived from src/project.v, pe_core.v, pe_lane.v, pe_imem.v, pe_trig.v, pe_latmon.v, host_loader.v",
        font(FONT_REG, 15),
        TEXT_SEC,
    )

    box(draw, (32, 100), (220, 88), "Board pins", ["ui_in[7:0]", "uio_in[7:0]", "ena / clk / rst_n"], CAT1)
    box(draw, (300, 100), (240, 88), "pe_sync2  2-FF", ["ui[0..7], uio[0..7]", "HOST_CS_N resets high", "ena=0 forces rst_n_i"], CAT2)
    box(draw, (588, 100), (280, 88), "host_loader  SPI", ["Mode 0, MSB first", "ID magic 0xD2C2", "IMEM / FIFO / CRC / start"], CAT4)
    box(draw, (916, 100), (300, 88), "pe_imem  shared", ["2x 256x16 SRAM macros", "next PC drives A_ADDR", "host writes mirrored"], CAT3)
    box(draw, (1264, 100), (264, 88), "Status uo_out", ["HOST_MISO / READY", "L0/L1 HALTED, RX_READY", "TRIG_ANY, HEARTBEAT"], CAT5)

    arrow(draw, (252, 144), (300, 144))
    arrow(draw, (540, 144), (588, 144))
    arrow(draw, (868, 144), (916, 144))
    arrow(draw, (1216, 144), (1264, 144))

    box(
        draw,
        (32, 250),
        (720, 210),
        "Lane 0   RESET_PC = 0   uio[3:0]",
        [
            "pe_decode   opcode[15:11]  payload[10:0]",
            "pe_alu      SHL SHR AND OR XOR ADD SUB NOT",
            "pe_regfile  ACC X Y OSR ISR CNT WDL WDH",
            "TX/RX pe_fifo depth 4     pe_crc 1..32",
            "pe_edge_sync helpers     pe_watchdog bound",
            "pins L0_P0..P3",
        ],
        CAT1,
    )
    box(
        draw,
        (808, 250),
        (720, 210),
        "Lane 1   RESET_PC = 128   uio[7:4]",
        [
            "identical pe_lane instance",
            "independent PC, pins, FIFOs, CRC, watchdog",
            "shared cycle counter from pe_core",
            "host CFG / CRC / edge writes are lane-selected",
            "cutthru flag per lane (CFG index 2)",
            "illegal opcode -> fault + halt     pins L1_P0..P3",
        ],
        CAT3,
    )
    # Orthogonal fetch from pe_imem down to both lanes.
    draw.line((1066, 188, 1066, 220), fill=ACCENT, width=2)
    draw.line((392, 220, 1168, 220), fill=ACCENT, width=2)
    arrow(draw, (392, 220), (392, 250))
    arrow(draw, (1168, 220), (1168, 250))

    box(draw, (32, 520), (480, 150), "pe_trig  4-line bus", ["SET holds a line until CLR", "EXT_TRIG sets line 0", "any_trig -> uo[6] TRIG_ANY", "cross-lane wake without GPIO"], CAT4)
    box(draw, (540, 520), (480, 150), "pe_latmon", ["start = trig[0] rising", "stop  = trig[1] rising", "records last / min / max / frames", "jitter = frames>=2 && min!=max"], CAT2)
    box(draw, (1048, 520), (480, 150), "Execute pipeline", ["pe_sync2          2 cycles", "fetch_valid       1 cycle after RUN", "pe_decode         0 (combo)", "ST_EXEC + pin drive  1 + 0"], ACCENT)

    draw.line((392, 460, 392, 490), fill=ACCENT, width=2)
    draw.line((1168, 460, 1168, 490), fill=ACCENT, width=2)
    draw.line((272, 490, 1168, 490), fill=ACCENT, width=2)
    arrow(draw, (272, 490), (272, 520))
    arrow(draw, (512, 595), (540, 595))

    text(
        draw,
        (32, 700),
        "Lane isolation: each lane owns one SRAM port. Host reads come from lane-0 while HOST_RUN is low.",
        font(FONT_REG, 16),
        TEXT_SEC,
    )
    text(
        draw,
        (32, 728),
        "ena=0 drives every output to 0 at once; rst_n=0 clears the protocol pins on the next clock. SRAM contents are undefined after power-down.",
        font(FONT_REG, 16),
        TEXT_SEC,
    )
    text(
        draw,
        (32, 768),
        "Sources: src/project.v lines 25-43 sync; src/pe_imem.v rising-edge fetch; src/pe_core.v fetch_valid and lane map.",
        font(FONT_REG, 15),
        TEXT_MUTED,
    )
    panel(draw, (32, 808, 1528, 888), BG_PANEL)
    text(draw, (48, 828), "Top module  tt_um_matthewk84_dual_pin_cpu     clock_hz 60000000     tiles 8x4     shuttle ttihp27a", font(FONT_MONO, 16), TEXT)
    text(draw, (48, 856), "16 Verilog sources listed in info.yaml. Instruction word is 16 bits. IMEM depth 256. FIFO depth 4.", font(FONT_REG, 15), TEXT_SEC)
    return im


def make_framing() -> Image.Image:
    w, h = 1560, 860
    im, draw = new_canvas(w, h)
    text(draw, (32, 22), f"Cut-through framing latency  |  {CLOCK_LABEL}", font(FONT_BOLD, 28), TEXT)
    text(
        draw,
        (32, 56),
        f"RTL and gate-level min == max. Times are cycle counts x {PERIOD_NS:.2f} ns, not separate analog measurements.",
        font(FONT_REG, 15),
        TEXT_SEC,
    )

    rows = [
        ("Cross-lane TRIG_ANY -> L1 P0", 2, duration(2), "cutthru_xt.s"),
        ("Pin-forward TRIG_ANY -> HALT", 6, duration(6), "cutthru_fwd.s"),
        ("TX SOF -> EOF", 44, duration(44), "cutthru_tx.s"),
        ("RX TRIG_ANY -> EOF", 46, duration(46), "cutthru_rx.s"),
        ("pe_latmon trig0 -> trig1 (RTL)", 47, duration(47), "cutthru_tx.s"),
        ("Loopback TX SOF -> RX EOF", 48, duration(48), "cutthru_loop.s"),
        ("TX SOF -> next SOF", 59, duration(59), "cutthru_tx.s"),
    ]
    max_cyc = 59
    left = 430
    bar_max = 620
    y = 108
    text(draw, (32, y), "Path", font(FONT_BOLD, 14), TEXT_MUTED)
    text(draw, (left, y), f"Cycles at {PERIOD_NS:.2f} ns", font(FONT_BOLD, 14), TEXT_MUTED)
    text(draw, (left + bar_max + 16, y), "Measured", font(FONT_BOLD, 14), TEXT_MUTED)
    y += 28
    for name, cyc, ns, prog in rows:
        text(draw, (32, y + 8), name, font(FONT_REG, 16), TEXT)
        bw = max(int(bar_max * cyc / max_cyc), 8)
        draw.rectangle((left, y, left + bar_max, y + 28), fill=BG_RAISED, outline=BORDER, width=1)
        draw.rectangle((left, y, left + bw, y + 28), fill=ACCENT)
        text(draw, (left + bar_max + 16, y + 6), f"{cyc} cyc   {ns}   {prog}", font(FONT_MONO, 14), TEXT)
        y += 46

    y += 10
    text(draw, (32, y), "Pin-to-lane-to-pin pipeline", font(FONT_BOLD, 20), TEXT)
    y += 36
    stages = [
        ("pe_sync2", "2 cyc", CAT1),
        ("fetch_valid", "1 cyc", CAT2),
        ("pe_decode", "0 combo", CAT3),
        ("ST_EXEC", "1 cyc", CAT4),
        ("pin drive", "0 reg", CAT5),
    ]
    x = 32
    for title, sub, color in stages:
        draw.rectangle((x, y, x + 250, y + 72), fill=BG_RAISED, outline=BORDER, width=1)
        draw.rectangle((x, y, x + 250, y + 6), fill=color)
        text(draw, (x + 14, y + 18), title, font(FONT_BOLD, 18), TEXT)
        text(draw, (x + 14, y + 44), sub, font(FONT_MONO, 16), TEXT_SEC)
        x += 270
        if x < 32 + 270 * 5:
            arrow(draw, (x - 20, y + 36), (x - 2, y + 36))

    y += 100
    panel(draw, (32, y, 1528, y + 150))
    text(draw, (48, y + 16), "Zero-jitter contract", font(FONT_BOLD, 18), TEXT)
    notes = [
        "CFG 2 (PE_CFG_CUTTHRU) makes a blocked PUSH/PULL retire in one cycle with tmo_flag set.",
        "cutthru_*.s programs use DELAY, not WAIT, leave the TX FIFO unused, and mark frames with trigger 0 / 1.",
        "WAIT, register DELAY, FIFO back-pressure, TRIG WAIT, and SYNC EDGE remain bounded but data-dependent.",
        "pe_watchdog arms only after load, so reset count 0 is not treated as expired.",
    ]
    yy = y + 48
    for note in notes:
        text(draw, (48, yy), note, font(FONT_REG, 15), TEXT_SEC)
        yy += 24
    return im


def make_metrics() -> Image.Image:
    w, h = 1560, 900
    im, draw = new_canvas(w, h)
    text(draw, (32, 22), f"Silicon metrics  |  commit {HARDEN['commit'][:7]}  |  run {HARDEN['run']}", font(FONT_BOLD, 26), TEXT)
    text(
        draw,
        (32, 56),
        f"Post-fill cell report and post-route timing. Claimed clock {CLOCK_LABEL}.",
        font(FONT_REG, 15),
        TEXT_SEC,
    )

    panel(draw, (32, 96, 860, 860))
    text(draw, (52, 114), "Post-fill cell area", font(FONT_BOLD, 20), TEXT)
    text(draw, (52, 142), f"Horizontal bars start at zero. Total placed+filled {HARDEN['total_area_um2']:,.0f} um^2.", font(FONT_REG, 14), TEXT_SEC)

    small = ("Buffer", "Clock buffer", "Inverter", "Clock inverter", "Antenna")
    other = sum(cell_area(name) for name in small)
    groups = [
        ("Fill cells", cell_area("Fill cells"), CAT6),
        ("Multi-input comb", cell_area("Multi-input combinational"), CAT1),
        ("SRAM macros", cell_area("SRAM macros"), CAT4),
        ("Sequential", cell_area("Sequential"), CAT3),
        ("Timing repair buf", cell_area("Timing repair buffer"), CAT2),
        ("Other buf/clk/inv/ant", other, CAT5),
    ]
    bars = [(name, area, f"{area:,.0f} um^2", color) for name, area, color in groups]
    max_area = cell_area("Fill cells")
    y = 180
    for name, area, label, color in bars:
        text(draw, (52, y), name, font(FONT_REG, 15), TEXT)
        bw = int(520 * area / max_area)
        draw.rectangle((52, y + 22, 52 + 520, y + 44), fill=BG_RAISED, outline=BORDER, width=1)
        draw.rectangle((52, y + 22, 52 + max(bw, 2), y + 44), fill=color)
        text(draw, (584, y + 24), label, font(FONT_MONO, 13), TEXT_SEC)
        y += 78
    text(draw, (52, 780), f"Active non-fill  {HARDEN['active_area_um2']:,.0f} um^2  =  {HARDEN['active_pct']:.1f}%", font(FONT_BOLD, 16), TEXT)
    text(draw, (52, 808), "Other = buffer + clock buffer + inverter + clock inverter + antenna.", font(FONT_REG, 13), TEXT_MUTED)
    text(draw, (52, 830), " + ".join(f"{name} {cell_area(name):,.0f}" for name in small) + f" = {other:,.0f}.", font(FONT_REG, 13), TEXT_MUTED)

    panel(draw, (884, 96, 1528, 860))
    text(draw, (904, 114), "Tool estimate, not claimed clock", font(FONT_BOLD, 20), CAUTION)
    text(draw, (904, 142), "LibreLane Possible Clock Frequencies", font(FONT_REG, 14), TEXT_SEC)

    estimate = HARDEN["fmax_estimate_mhz"]
    corners = [
        ("nom_slow_1p08V_125C", estimate["slow"], CAT4),
        ("nom_typ_1p20V_25C", estimate["typ"], CAT1),
        ("nom_fast_1p32V_m40C", estimate["fast"], CAT3),
    ]
    max_f = 200.0
    chart_l, chart_r = 940, 1480
    chart_t, chart_b = 200, 620
    draw.rectangle((chart_l, chart_t, chart_r, chart_b), outline=BORDER, width=1)
    claimed = 1000 / PERIOD_NS
    cx = chart_l + int((chart_r - chart_l) * claimed / max_f)
    draw.line((cx, chart_t, cx, chart_t + 36), fill=CAUTION, width=2)
    text(draw, (cx + 6, chart_t + 8), f"claimed {claimed:.0f} MHz", font(FONT_BOLD, 13), CAUTION)

    y = 250
    for name, freq, color in corners:
        text(draw, (904, y), f"{name}    {freq:.2f} MHz", font(FONT_MONO, 13), TEXT)
        bw = int((chart_r - chart_l) * freq / max_f)
        draw.rectangle((chart_l, y + 22, chart_l + bw, y + 50), fill=color)
        draw.line((cx, y + 18, cx, y + 54), fill=CAUTION, width=2)
        y += 100

    text(draw, (904, 650), "X axis: 0 to 200 MHz tool estimate", font(FONT_REG, 14), TEXT_MUTED)
    text(draw, (904, 678), "The vertical marks are the hardened", font(FONT_REG, 14), TEXT_SEC)
    text(draw, (904, 700), f"CLOCK_PERIOD of {PERIOD_NS:.2f} ns. Bar lengths", font(FONT_REG, 14), TEXT_SEC)
    text(draw, (904, 722), "are not a claimed operating frequency.", font(FONT_REG, 14), TEXT_SEC)
    timing = HARDEN["corners"]
    slack = f"Setup slack {timing['slow']['setup_slack_ns']:+.2f} ns slow    Hold slack {timing['fast']['hold_slack_ns']:+.2f} ns fast"
    slew = " / ".join(str(timing[name]["max_slew"]) for name in ("slow", "typ", "fast"))
    text(draw, (904, 760), "Setup violations: 0    Hold violations: 0", font(FONT_BOLD, 15), OK)
    text(draw, (904, 788), slack, font(FONT_REG, 14), TEXT_SEC)
    text(draw, (904, 816), f"Max slew {slew}  slow/typ/fast    Max cap {timing['slow']['max_cap']}", font(FONT_REG, 14), CAUTION)
    return im


def make_pinout() -> Image.Image:
    w, h = 1560, 980
    im, draw = new_canvas(w, h)
    text(draw, (32, 22), "Tiny Tapeout 8x4 pinout and RP2350 reload", font(FONT_BOLD, 28), TEXT)
    text(draw, (32, 56), "Pin names from info.yaml. Reload sequence from README.md and docs/architecture.md.", font(FONT_REG, 15), TEXT_SEC)

    groups = [
        ("ui[7:0]  inputs", CAT1, [
            ("ui[0]", "HOST_SCK"),
            ("ui[1]", "HOST_CS_N"),
            ("ui[2]", "HOST_MOSI"),
            ("ui[3]", "HOST_RUN"),
            ("ui[4]", "HOST_STEP"),
            ("ui[5]", "EXT_TRIG"),
            ("ui[6]", "SPARE_IN0"),
            ("ui[7]", "SPARE_IN1"),
        ]),
        ("uo[7:0]  outputs", CAT3, [
            ("uo[0]", "HOST_MISO"),
            ("uo[1]", "HOST_READY"),
            ("uo[2]", "L0_HALTED"),
            ("uo[3]", "L1_HALTED"),
            ("uo[4]", "L0_RX_READY"),
            ("uo[5]", "L1_RX_READY"),
            ("uo[6]", "TRIG_ANY"),
            ("uo[7]", "HEARTBEAT"),
        ]),
        ("uio[7:0]  bidirectional", CAT4, [
            ("uio[0]", "L0_P0"),
            ("uio[1]", "L0_P1"),
            ("uio[2]", "L0_P2"),
            ("uio[3]", "L0_P3"),
            ("uio[4]", "L1_P0"),
            ("uio[5]", "L1_P1"),
            ("uio[6]", "L1_P2"),
            ("uio[7]", "L1_P3"),
        ]),
    ]
    x = 32
    for title, color, pins in groups:
        panel(draw, (x, 100, x + 480, 520))
        draw.rectangle((x, 100, x + 480, 108), fill=color)
        text(draw, (x + 16, 122), title, font(FONT_BOLD, 18), TEXT)
        yy = 162
        for pin, name in pins:
            draw.rectangle((x + 16, yy, x + 464, yy + 38), fill=BG_RAISED, outline=BORDER, width=1)
            text(draw, (x + 28, yy + 10), pin, font(FONT_MONO, 16), TEXT_SEC)
            text(draw, (x + 140, yy + 10), name, font(FONT_MONO_B, 16), TEXT)
            yy += 42
        x += 504

    text(draw, (32, 548), "RP2350 power-down reload", font(FONT_BOLD, 20), TEXT)
    steps = [
        ("1", "ena=0", "Tile deselected. State and SRAM contents lost."),
        ("2", "Reset", "Select tile, pulse rst_n, hold HOST_RUN low."),
        ("3", "Read ID", "Host opcode 0x01 returns 0xD2C2."),
        ("4", "Load + run", "Write 256x16 IMEM, START, raise HOST_RUN."),
    ]
    x = 32
    for num, title, body in steps:
        draw.rectangle((x, 588, x + 360, 760), fill=BG_RAISED, outline=BORDER, width=1)
        draw.rectangle((x, 588, x + 8, 760), fill=ACCENT)
        text(draw, (x + 24, 608), f"Step {num}", font(FONT_BOLD, 14), ACCENT)
        text(draw, (x + 24, 636), title, font(FONT_BOLD, 22), TEXT)
        yy = 678
        for line in wrap_text(draw, body, font(FONT_REG, 15), 312):
            text(draw, (x + 24, yy), line, font(FONT_REG, 15), TEXT_SEC)
            yy += 22
        x += 380

    text(draw, (32, 792), "HOST_SCK must be slower than clk so the 2-FF synchronizers can see each edge.", font(FONT_REG, 16), TEXT_SEC)
    text(draw, (32, 820), "I2C needs external Pmod pull-ups. USB and 10BASE-T need an external transceiver.", font(FONT_REG, 16), TEXT_SEC)
    text(draw, (32, 848), "ena=0 drives all outputs and output enables to 0 at once; rst_n=0 clears the protocol pins on the next clock.", font(FONT_REG, 16), TEXT_SEC)
    text(draw, (32, 888), "ASIC pins are digital 3.3 V on the Tiny Tapeout demo board.", font(FONT_REG, 16), TEXT_MUTED)
    text(draw, (32, 916), "host/pe_loader.py does these steps on the RP2350. It is simulated, not yet run on a board.", font(FONT_REG, 16), TEXT_MUTED)
    return im


def make_isa() -> Image.Image:
    w, h = 1560, 1100
    im, draw = new_canvas(w, h)
    text(draw, (32, 22), "16-bit instruction encoding  |  src/pe_isa.vh", font(FONT_BOLD, 28), TEXT)
    text(draw, (32, 56), "Opcode occupies bits [15:11]. Payload occupies bits [10:0]. Illegal opcode > 0x13 halts the lane.", font(FONT_REG, 15), TEXT_SEC)

    # Bit ruler
    bit_w = 88
    x0 = 48
    y0 = 100
    for i, bit in enumerate(range(15, -1, -1)):
        x = x0 + i * bit_w
        fill = ACCENT if bit >= 11 else BG_RAISED
        fg = BG_APP if bit >= 11 else TEXT
        draw.rectangle((x, y0, x + bit_w - 4, y0 + 44), fill=fill, outline=BORDER, width=1)
        text(draw, (x + (bit_w - 4) // 2, y0 + 22), str(bit), font(FONT_MONO_B, 16), fg, anchor="mm")
    text(draw, (x0, y0 + 54), "opcode [15:11]", font(FONT_BOLD, 14), ACCENT)
    text(draw, (x0 + 5 * bit_w, y0 + 54), "payload [10:0]", font(FONT_BOLD, 14), TEXT_SEC)

    headers = ["Op", "Mnemonic", "Payload fields from pe_isa.vh / pe_lane.v / pe_decode.v"]
    rows = [
        ("00", "NOP", "payload 0"),
        ("01", "SET", "[10:9] pin   [8] value"),
        ("02", "OUT", "[10:9] pin   [8] 0=LSB / 1=MSB   shifts OSR"),
        ("03", "OE", "[10:9] pin   [8] output enable"),
        ("04", "IN", "[10:9] pin   [8] direction   shifts ISR"),
        ("05", "WAIT", "[10:9] mode   [8:7] pin   [6] polarity"),
        ("06", "DELAY", "[10] side-set   [9:8] src   [7:0] count"),
        ("07", "LDI", "[10:8] register   [7:0] immediate"),
        ("08", "MOV", "[10:8] dest   [7:5] source"),
        ("09", "ALU", "[10:8] op   [7:5] register   [4:0] imm5"),
        ("0A", "JMP", "[10:8] condition   [7:0] address"),
        ("0B", "DJNZ", "[10:8] register   [7:0] address"),
        ("0C", "FIFO", "[10] 0=PUSH ISR   1=PULL TX to OSR"),
        ("0D", "TRIG", "[10] 0=set/clr 1=wait   [9:8] id   [7] clear"),
        ("0E", "CRC", "[10:9] init / step ACC / step pin / read"),
        ("0F", "TSCAP", "capture 16-bit cycle counter"),
        ("10", "SYNC", "[10:8] mode   [1:0] pin"),
        ("11", "HALT", "stop the lane"),
        ("12", "CFG", "[10:8] index   [7:0] value"),
        ("13", "GET", "[10:8] dest   [7:5] selector"),
    ]
    y = 190
    draw.rectangle((32, y, 1528, y + 32), fill=BG_RAISED, outline=BORDER, width=1)
    text(draw, (44, y + 8), headers[0], font(FONT_BOLD, 14), TEXT_MUTED)
    text(draw, (100, y + 8), headers[1], font(FONT_BOLD, 14), TEXT_MUTED)
    text(draw, (240, y + 8), headers[2], font(FONT_BOLD, 14), TEXT_MUTED)
    y += 32
    for i, (op, mn, fields) in enumerate(rows):
        bg = BG_PANEL if i % 2 == 0 else BG_RAISED
        draw.rectangle((32, y, 1528, y + 36), fill=bg, outline=BORDER, width=1)
        text(draw, (44, y + 9), op, font(FONT_MONO, 15), ACCENT)
        text(draw, (100, y + 9), mn, font(FONT_MONO_B, 15), TEXT)
        text(draw, (240, y + 9), fields, font(FONT_REG, 15), TEXT_SEC)
        y += 36

    y += 16
    text(draw, (32, y), "CFG indices:  0 SHIFTDIR (defined; pe_lane currently applies JMPPIN and CUTTHRU)    1 JMPPIN    2 CUTTHRU", font(FONT_REG, 15), TEXT_SEC)
    y += 26
    text(draw, (32, y), "WAIT modes: LVL RISE FALL EDGE     CRC: INIT STEP_ACC STEP_PIN READ     SYNC: RST EDGE NRZI STUF MAN MAJ", font(FONT_REG, 15), TEXT_SEC)
    y += 26
    text(draw, (32, y), "GET: STATUS TSL TSH CRC0 CRC1 CRC2 CRC3 FIFOST     Registers: ACC X Y OSR ISR CNT WDL WDH", font(FONT_REG, 15), TEXT_SEC)
    return im


def make_roadmap() -> Image.Image:
    w, h = 1560, 860
    im, draw = new_canvas(w, h)
    text(draw, (32, 22), "Submission track  |  Jane Street Protocol Emulator ASIC", font(FONT_BOLD, 26), TEXT)
    text(draw, (32, 56), "Issues #1 through #18 are implemented. #19, the submission itself, is open. Deadline 18 Jan 2027 23:59 AoE.", font(FONT_REG, 15), TEXT_SEC)

    stages = [
        ("Silicon", OK, ["#1 Dual-Engine v2", "#11 60 MHz clock", "#12 GDS metrics"]),
        ("Framing", OK, ["#2 cut-through", "#3 CRC", "#4 wire format", "#5 jitter bench"]),
        ("Verification", OK, ["#6-#8 Hardcaml", "#9 fuzzer", "#10 k-induction", "#18 Power of Ten CI"]),
        ("Protocols", OK, ["#13 USB low speed", "#14 Ethernet", "#15 JTAG"]),
        ("Hardware", CAT4, ["#16 Zybo build", "#17 loader, Pmod", "not run on a board"]),
        ("Target", CRITICAL, ["#19 Final submission", "18 Jan 2027", "23:59 AoE"]),
    ]
    x = 32
    y = 120
    box_w = 229
    for i, (title, color, lines) in enumerate(stages):
        draw.rectangle((x, y, x + box_w, y + 280), fill=BG_PANEL, outline=BORDER, width=1)
        draw.rectangle((x, y, x + box_w, y + 8), fill=color)
        text(draw, (x + 14, y + 24), title, font(FONT_BOLD, 18), TEXT)
        yy = y + 64
        for line in lines:
            text(draw, (x + 14, yy), line, font(FONT_REG, 15), TEXT_SEC)
            yy += 28
        if i < len(stages) - 1:
            arrow(draw, (x + box_w + 4, y + 140), (x + box_w + 20, y + 140), color)
        x += box_w + 24

    panel(draw, (32, 440, 1528, 820))
    text(draw, (52, 460), "What is left", font(FONT_BOLD, 20), TEXT)
    groups = [
        ("Zybo Z7-20", "Run the Vivado build and the loopback on the board"),
        ("Demo board", "Run host/pe_loader.py on the RP2350 against real silicon"),
        ("Pmod", "Capture hardware/pmod in a schematic tool, build it, and test it"),
        ("Ethernet", "A 10 Mbps transmitter needs a faster host FIFO path; receive runs at 10 Mbps"),
        ("JTAG", "SWD is not implemented"),
        ("Submission", "#19 final Jane Street package, due 18 January 2027 11:59 pm AoE"),
    ]
    yy = 504
    for name, body in groups:
        text(draw, (52, yy), name, font(FONT_BOLD, 15), ACCENT)
        text(draw, (200, yy), body, font(FONT_REG, 15), TEXT_SEC)
        yy += 36
    return im


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--gds-render", type=Path, default=None)
    parser.add_argument("--out", type=Path, default=OUT_DIR)
    args = parser.parse_args()

    src, provenance = load_gds_render(args.gds_render)
    print(f"die source: {provenance}")
    out = args.out
    out.mkdir(parents=True, exist_ok=True)

    save_png(make_die_clean(src), out / "die-render-clean.png")
    save_png(make_die_annotated(src), out / "die-floorplan-annotated.png")
    save_png(make_architecture(), out / "architecture-block-diagram.png")
    save_png(make_framing(), out / "framing-latency-timeline.png")
    save_png(make_metrics(), out / "silicon-metrics-area-timing.png")
    save_png(make_pinout(), out / "pinout-host-reload.png")
    save_png(make_isa(), out / "isa-encoding-map.png")
    save_png(make_roadmap(), out / "roadmap-submission-track.png")
    print(f"die provenance: {provenance}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
