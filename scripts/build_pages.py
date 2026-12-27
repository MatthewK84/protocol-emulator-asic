#!/usr/bin/env python3
"""Assemble the GitHub Pages tree and generate site data from repository sources."""

from __future__ import annotations

import argparse
import json
import re
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SITE = ROOT / "site"
DOCS_IMAGES = ROOT / "docs" / "images"
PROGRAMS = ROOT / "programs"

PNGS = [
    "die-render-clean.png",
    "die-floorplan-annotated.png",
    "architecture-block-diagram.png",
    "framing-latency-timeline.png",
    "silicon-metrics-area-timing.png",
    "pinout-host-reload.png",
    "isa-encoding-map.png",
    "roadmap-submission-track.png",
]

MODULE_ROLES = {
    "project.v": "Tiny Tapeout top. Synchronizes ui_in/uio_in and instantiates pe_core.",
    "pe_sync2.v": "Two-flop synchronizer for asynchronous board inputs.",
    "pe_fifo.v": "Depth-4, 8-bit FIFO. Overflow and underflow are ignored.",
    "pe_watchdog.v": "16-bit stall bound. Arms only after load. Zero means 65536 cycles.",
    "pe_alu.v": "Combinational 8-bit ALU. Shift amount 0 is treated as 1.",
    "pe_crc.v": "Programmable bit-serial CRC/LFSR, width 1..32, optional reflect.",
    "pe_edge_sync.v": "Edge, NRZI, stuff, Manchester, and majority helpers.",
    "sram_bb.v": "Black-box declaration of the IHP SRAM macro for synthesis and lint.",
    "pe_imem.v": "Two 256x16 SRAM macros. The next PC drives the address pins directly.",
    "pe_decode.v": "Static field decode of one 16-bit instruction word.",
    "pe_regfile.v": "Eight 8-bit registers. Synchronous write, async read.",
    "pe_trig.v": "Four-line cross-lane trigger bus. SET holds until CLR.",
    "pe_latmon.v": "Counts cycles from trigger 0 rising to trigger 1 rising.",
    "pe_lane.v": "One cycle-exact pin engine. Rule 4 exception for the execute case.",
    "host_loader.v": "Mode-0 MSB-first SPI host loader. Illegal opcodes set sticky fault.",
    "pe_core.v": "Shared IMEM, host loader, trigger bus, FIFOs, cycle counter, two lanes.",
}

ISA_FIELDS = {
    "NOP": "payload 0",
    "SET": "[10:9] pin, [8] value",
    "OUT": "[10:9] pin, [8] 0=LSB / 1=MSB, shifts OSR",
    "OE": "[10:9] pin, [8] output enable",
    "IN": "[10:9] pin, [8] direction, shifts ISR",
    "WAIT": "[10:9] mode, [8:7] pin, [6] polarity; timeout from WDH:WDL",
    "DELAY": "[7:0] count, or [9:8]=1 for X, 2 for {Y,X}; [10] side-set",
    "LDI": "[10:8] register, [7:0] immediate",
    "MOV": "[10:8] dest, [7:5] source",
    "ALU": "[10:8] op, [7:5] register, [4:0] immediate",
    "JMP": "[10:8] condition, [7:0] address",
    "DJNZ": "[10:8] register, [7:0] address",
    "FIFO": "[10] 0=PUSH ISR to RX, 1=PULL TX to OSR",
    "TRIG": "[10] 0=set/clear, 1=wait; [9:8] id; [7] clear",
    "CRC": "[10:9] init / step ACC / step pin / read",
    "TSCAP": "capture the 16-bit cycle counter",
    "SYNC": "[10:8] mode, [1:0] pin",
    "HALT": "stop the lane",
    "CFG": "[10:8] index, [7:0] value",
    "GET": "[10:8] dest, [7:5] selector",
}

ISA_CLASS = {
    "NOP": "control",
    "SET": "pin",
    "OUT": "pin",
    "OE": "pin",
    "IN": "pin",
    "WAIT": "pin",
    "DELAY": "timing",
    "LDI": "data",
    "MOV": "data",
    "ALU": "data",
    "JMP": "control",
    "DJNZ": "control",
    "FIFO": "host",
    "TRIG": "trigger",
    "CRC": "crc",
    "TSCAP": "timing",
    "SYNC": "sync",
    "HALT": "control",
    "CFG": "config",
    "GET": "data",
}

ISA_CYCLES = {
    "NOP": "1",
    "SET": "1",
    "OUT": "1",
    "OE": "1",
    "IN": "1",
    "WAIT": "1 if already true, else stall until event or watchdog",
    "DELAY": "N cycles, N from immediate or register",
    "LDI": "1",
    "MOV": "1",
    "ALU": "1",
    "JMP": "1",
    "DJNZ": "1",
    "FIFO": "1 if ready or cutthru, else stall",
    "TRIG": "1 for set/clear; WAIT stalls until line or watchdog",
    "CRC": "1",
    "TSCAP": "1",
    "SYNC": "1, except EDGE which stalls",
    "HALT": "1",
    "CFG": "1",
    "GET": "1",
}

HOST_PAYLOAD = {
    "NOP": "none",
    "ID": "returns D2 C2",
    "WR_IMEM": "addr, data_hi, data_lo",
    "RD_IMEM": "addr, then two data bytes",
    "WR_CFG": "lane, index, value",
    "RD_STAT": "returns status byte",
    "TX_PUSH": "lane, byte",
    "RX_POP": "lane, then one data byte",
    "START": "lane mask",
    "HALT": "lane mask",
    "ENG_RST": "none; keeps IMEM, resets engines",
    "RD_TS": "lane, then two timestamp bytes",
    "WR_CRC": "lane, field, 4 data bytes",
    "WR_EDGE": "lane, config byte",
    "RD_FAULT": "returns fault sticky bits",
}

PROGRAM_PURPOSE = {
    "uart_tx.s": "8N1 UART transmit on lane 0 P0",
    "uart_rx.s": "8N1 UART receive on lane 0 P1",
    "spi_mode0.s": "SPI controller mode 0",
    "spi_mode1.s": "SPI controller mode 1",
    "spi_mode2.s": "SPI controller mode 2",
    "spi_mode3.s": "SPI controller mode 3",
    "i2c_write.s": "Open-drain I2C write of one byte",
    "i2c_400k_note.s": "I2C address phase at simulation speed; notes for 400 kHz",
    "crc_frame.s": "Host-configured CRC over one byte",
    "cross_trigger.s": "Lane 0 sets trigger 0; lane 1 waits and timestamps",
    "cutthru_tx.s": "Cut-through TX, four identical frames",
    "cutthru_rx.s": "Cut-through RX started by trigger 0",
    "cutthru_loop.s": "Dual-lane cut-through loopback",
    "cutthru_fwd.s": "Pin-forward sample after trigger 0",
    "cutthru_xt.s": "Cross-lane cut-through trigger to lane 1 P0",
    "crc_stream.s": "Streaming CRC on lane 0 with a verdict from lane 1",
    "wire_frame.s": "Binary wire format, both lanes, with SFD lock, CRC-8 and timestamps",
    "wire_frame_tx.s": "Lane 0 transmitter of the wire format",
    "usb_ls.s": "Low-speed USB packets: lane 0 sends, lane 1 receives",
    "jtag_idcode.s": "JTAG probe on lane 0, target TAP on lane 1",
    "eth_10baset.s": "802.3 frames with Manchester coding at 1.5 Mbps, both directions",
    "eth_10baset_rx.s": "10BASE-T frame check and length at 10 Mbps, receive only",
}

PIN_GROUPS = {
    "HOST_SCK": "Host",
    "HOST_CS_N": "Host",
    "HOST_MOSI": "Host",
    "HOST_RUN": "Host",
    "HOST_STEP": "Host",
    "HOST_MISO": "Host",
    "HOST_READY": "Host",
    "EXT_TRIG": "Trigger",
    "TRIG_ANY": "Trigger",
    "L0_HALTED": "Status",
    "L1_HALTED": "Status",
    "L0_RX_READY": "Status",
    "L1_RX_READY": "Status",
    "HEARTBEAT": "Status",
    "SPARE_IN0": "Spare",
    "SPARE_IN1": "Spare",
    "L0_P0": "Lane 0",
    "L0_P1": "Lane 0",
    "L0_P2": "Lane 0",
    "L0_P3": "Lane 0",
    "L1_P0": "Lane 1",
    "L1_P1": "Lane 1",
    "L1_P2": "Lane 1",
    "L1_P3": "Lane 1",
}


def parse_info_yaml(text: str) -> dict:
    data: dict = {"project": {}, "pinout": {}, "source_files": []}
    section = None
    for raw in text.splitlines():
        line = raw.split("#", 1)[0].rstrip()
        if not line.strip():
            continue
        if line.startswith("project:"):
            section = "project"
            continue
        if line.startswith("pinout:"):
            section = "pinout"
            continue
        if line.startswith("yaml_version:"):
            data["yaml_version"] = line.split(":", 1)[1].strip()
            continue
        if section == "project":
            if "source_files:" in line:
                section = "sources"
                continue
            m = re.match(r"\s+([A-Za-z0-9_]+):\s*(.*)$", line)
            if m:
                data["project"][m.group(1)] = m.group(2).strip().strip('"')
        elif section == "sources":
            m = re.match(r'\s+-\s+"([^"]+)"', line)
            if m:
                data["source_files"].append(m.group(1))
            elif re.match(r"\S", line):
                section = None
        elif section == "pinout":
            m = re.match(r'\s+([A-Za-z0-9_\[\]]+):\s*"([^"]*)"', line)
            if m:
                data["pinout"][m.group(1)] = m.group(2)
    return data


def parse_localparams(path: Path) -> list[dict]:
    rows = []
    for line in path.read_text(encoding="utf-8").splitlines():
        m = re.search(
            r"localparam\s+\[(\d+):(\d+)\]\s+([A-Z0-9_]+)\s+=\s+([^;]+);",
            line,
        )
        if not m:
            continue
        width = int(m.group(1)) - int(m.group(2)) + 1
        raw = m.group(4).strip()
        rows.append({"name": m.group(3), "width": width, "value": raw})
    return rows


def hex_or_dec(token: str) -> str:
    token = token.strip()
    m = re.match(r"\d+'([hHdDbB])([0-9A-Fa-f]+)$", token)
    if m:
        base = {"h": 16, "H": 16, "d": 10, "D": 10, "b": 2, "B": 2}[m.group(1)]
        return f"0x{int(m.group(2), base):X}" if base == 16 else str(int(m.group(2), base))
    m = re.match(r"\d+'d(\d+)$", token)
    if m:
        return m.group(1)
    return token


def build_project_data() -> dict:
    harden = json.loads((ROOT / "docs" / "harden.json").read_text(encoding="utf-8"))
    info = parse_info_yaml((ROOT / "info.yaml").read_text(encoding="utf-8"))
    isa_params = parse_localparams(ROOT / "src" / "pe_isa.vh")
    host_params = parse_localparams(ROOT / "src" / "pe_host.vh")

    opcodes = []
    for row in isa_params:
        if not row["name"].startswith("PE_OP_"):
            continue
        mnemonic = row["name"][6:]
        opcodes.append(
            {
                "opcode": hex_or_dec(row["value"]),
                "mnemonic": mnemonic,
                "class": ISA_CLASS.get(mnemonic, "other"),
                "fields": ISA_FIELDS.get(mnemonic, ""),
                "cycles": ISA_CYCLES.get(mnemonic, ""),
                "source": "src/pe_isa.vh",
            }
        )

    def group(prefix: str) -> list[dict]:
        out = []
        for row in isa_params:
            if row["name"].startswith(prefix):
                out.append(
                    {
                        "name": row["name"],
                        "value": hex_or_dec(row["value"]),
                    }
                )
        return out

    host_cmds = []
    id_magic = "0xD2C2"
    for row in host_params:
        if row["name"] == "PE_ID_MAGIC":
            id_magic = hex_or_dec(row["value"])
            continue
        if row["name"].startswith("PE_H_"):
            short = row["name"][5:]
            host_cmds.append(
                {
                    "opcode": hex_or_dec(row["value"]),
                    "name": short,
                    "payload": HOST_PAYLOAD.get(short, ""),
                    "source": "src/pe_host.vh",
                }
            )

    modules = []
    for name in info["source_files"]:
        path = ROOT / "src" / name
        modules.append(
            {
                "file": f"src/{name}",
                "lines": len(path.read_text(encoding="utf-8").splitlines()) if path.exists() else 0,
                "role": MODULE_ROLES.get(name, ""),
            }
        )

    pins = []
    for key, name in info["pinout"].items():
        pins.append(
            {
                "pin": key,
                "name": name,
                "group": PIN_GROUPS.get(name, "Other"),
            }
        )

    programs = []
    for path in sorted(PROGRAMS.glob("*.s")):
        text = path.read_text(encoding="utf-8")
        programs.append(
            {
                "file": path.name,
                "lines": len(text.splitlines()),
                "purpose": PROGRAM_PURPOSE.get(path.name, path.name),
                "source": text,
            }
        )

    slew = [harden["corners"][name]["max_slew"] for name in ("slow", "typ", "fast")]
    return {
        "generated_from": [
            "info.yaml",
            "src/pe_isa.vh",
            "src/pe_host.vh",
            "programs/*.s",
            "src/*.v line counts",
            "docs/harden.json, written by scripts/harden_summary.py",
        ],
        "project": info["project"],
        "top_module": info["project"].get("top_module"),
        "clock_hz": int(info["project"]["clock_hz"]),
        "clock_period_ns": harden["clock_period_ns"],
        "tiles": info["project"].get("tiles"),
        "id_magic": id_magic,
        "deadline": "18 January 2027, 23:59 AoE",
        "repo": "https://github.com/MatthewK84/protocol-emulator-asic",
        "pages": "https://matthewk84.github.io/protocol-emulator-asic/",
        "viewer": "https://matthewk84.github.io/protocol-emulator-asic/viewer/",
        "modules": modules,
        "pins": pins,
        "opcodes": opcodes,
        "registers": group("PE_REG_"),
        "alu_ops": group("PE_ALU_"),
        "jmp_conds": group("PE_JMP_"),
        "wait_modes": group("PE_WAIT_"),
        "crc_ops": group("PE_CRC_"),
        "sync_modes": group("PE_SYNC_"),
        "get_sels": group("PE_GET_"),
        "cfg_indices": group("PE_CFG_"),
        "host_commands": host_cmds,
        "programs": programs,
        "harden": harden,
        "metrics_63b42d5": {
            "commit": "63b42d583b15c136b9c80eaa00a0e850a6d83886",
            "run": "51652944603",
            "die_um": "1724.16 x 710.64",
            "die_area_um2": 1225257.06,
            "core_area_um2": 1208172.67,
            "sram_area_um2": 56254.21,
            "fill_area_um2": 950498.84,
            "comb_area_um2": 84678.05,
            "seq_area_um2": 53789.70,
            "timing_repair_um2": 30215.20,
            "other_area_um2": 23518.26,
            "total_area_um2": 1198954.26,
            "active_area_um2": 248455.42,
            "active_pct": 20.72,
            "fill_pct": 79.3,
            "fmax_slow_mhz": 75.7136,
            "fmax_typ_mhz": 121.0560,
            "fmax_fast_mhz": 185.7374,
            "max_cap": 3,
            "max_slew_slow": 10,
            "power_w": "3.43e-03",
            "vpwr_avg_irdrop_v": "6.12e-06",
            "vpwr_worst_irdrop_v": "8.84e-05",
            "vgnd_avg_irdrop_v": "5.59e-06",
            "vgnd_worst_irdrop_v": "7.35e-05",
            "gl_tests": "TESTS=16 PASS=16 FAIL=0 SKIP=0",
            "drc_route": 0,
            "lvs": "Circuits match uniquely",
        },
        "latency": [
            {"path": "Cross-lane TRIG_ANY to L1 P0", "cycles": 2, "program": "cutthru_xt.s"},
            {"path": "Pin-forward TRIG_ANY to HALT", "cycles": 6, "program": "cutthru_fwd.s"},
            {"path": "TX SOF to EOF", "cycles": 44, "program": "cutthru_tx.s"},
            {"path": "RX TRIG_ANY to EOF", "cycles": 46, "program": "cutthru_rx.s"},
            {"path": "pe_latmon trig0 to trig1 (RTL)", "cycles": 47, "program": "cutthru_tx.s"},
            {"path": "Loopback TX SOF to RX EOF", "cycles": 48, "program": "cutthru_loop.s"},
            {"path": "TX SOF to next SOF", "cycles": 59, "program": "cutthru_tx.s"},
        ],
        "warnings": [
            {"status": "WARN", "item": "PNR_SDC_FILE unset", "detail": "LibreLane used the generic fallback SDC for OpenROAD PnR steps."},
            {"status": "WARN", "item": "SIGNOFF_SDC_FILE unset", "detail": "LibreLane used the generic fallback SDC for signoff STA."},
            {"status": "WARN", "item": "GeneratePDN PSM-0038", "detail": "Unconnected VPWR shape warnings. Early PDN check, superseded by post-PSM-view IR-drop."},
            {"status": "WARN", "item": "GeneratePDN PSM-0039", "detail": "Unconnected instance u_core.u_imem.sram0/VDD! at (121.760um, 95.152um), plus 3 similar warnings."},
            {"status": "WARN", "item": "GeneratePDN PSM-0069", "detail": "Grid check for VPWR failed, plus 4 similar warnings. Later IR-drop after Project.SramPsmView reported all VPWR and VGND shapes connected."},
            {"status": "WARN", "item": "GRT-0281 clk fanout", "detail": "Net clk has a large fanout before clock tree synthesis."},
            {"status": "WARN", "item": "PowerGridViolations", "detail": f"{harden['power_grid_violations']} power grid violations reported by OpenROAD PSM. Checker text says these may be ignored if LVS passes."},
            {"status": "WARN", "item": "CTS-0041", "detail": "Nets with a single sink during clock tree synthesis."},
            {"status": "WARN", "item": "DRT-0349", "detail": "LEF58_ENCLOSURE with no CUTCLASS is not supported. Skipping for layer Cont, plus 13 similar warnings."},
            {"status": "WARN", "item": "WireLength threshold", "detail": "Threshold for long wires is not set. The checker was skipped."},
            {"status": "WARN", "item": "VSRC_LOC_FILES unset", "detail": "IR-drop analysis may be inaccurate. Log says the warning may be ignored when the design is not a top-level chip integration."},
            {"status": "WARN", "item": f"{harden['illegal_overlaps']} Magic illegal overlaps", "detail": "Metal4 power stripes over the SRAM LEF obstruction band. The GDS has no Metal4 there. ERROR_ON_ILLEGAL_OVERLAPS is 0."},
            {"status": "WARN", "item": "MaxSlew", "detail": f"{slew[0]} slow, {slew[1]} typ, {slew[2]} fast. All are SRAM macro pins."},
            {"status": "WARN", "item": "MaxCap", "detail": f"{harden['corners']['slow']['max_cap']} violators in each corner. All are SRAM data outputs."},
            {"status": "WARN", "item": "KLayout DRC count", "detail": "klayout__drc_error__count not reported because KLayout.DRC was skipped. Precheck supplied the KLayout DRC result."},
            {"status": "WARN", "item": "Magic DRC count", "detail": "magic__drc_error__count not reported because Magic.DRC was skipped."},
        ],
        "roadmap_open": [
            {"id": 19, "cat": ["Submission"], "labels": "submission, priority-high", "title": "[Submission] Final Jane Street ASIC competition submission package (due Jan 18, 2027 11:59pm AoE)"},
        ],
        "roadmap_done": [
            {"id": "#1", "title": "Dual-Engine Pin CPU v2 protocol emulator", "status": "DONE"},
            {"id": "#2 #4", "title": "Cut-through framing and the fixed-offset wire format", "status": "DONE"},
            {"id": "#3 #5", "title": "Streaming CRC-5/15/16/32 and the latency and jitter benchmark", "status": "DONE"},
            {"id": "#6 #7 #8", "title": "Hardcaml reference model, differential co-simulation, formal equivalence", "status": "DONE"},
            {"id": "#9 #10 #18", "title": "Fuzzer, unbounded k-induction proofs, Power of Ten audit in CI", "status": "DONE"},
            {"id": "#11 #12", "title": "60 MHz harden and recorded GDS metrics", "status": "DONE"},
            {"id": "#13 #14 #15", "title": "USB low speed, Ethernet and JTAG programs. 10 Mbps Ethernet is receive only. SWD is not implemented.", "status": "DONE"},
            {"id": "#16", "title": "Zybo Z7-20 build and loopback. Not run in Vivado or on the board.", "status": "NOT RUN"},
            {"id": "#17", "title": "RP2350 loader and Pmod design. Loader simulated; Pmod is a paper design.", "status": "NOT RUN"},
        ],
    }


VIEWER_HTML = """<!DOCTYPE html>
<html lang="en" data-theme="dark">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>Tiny Tapeout 3D GDS viewer</title>
  <style>
    html, body { margin: 0; background: #0B0E12; color: #E3E7ED; font-family: system-ui, sans-serif; }
    main { max-width: 720px; margin: 0 auto; padding: 24px 16px; }
    a { color: #4C90F0; }
    img { max-width: 100%; height: auto; border: 1px solid #2D3643; }
    .btn { display: inline-block; margin: 8px 8px 0 0; padding: 8px 12px; border: 1px solid #2D3643; color: #E3E7ED; text-decoration: none; border-radius: 2px; background: #171D25; }
  </style>
</head>
<body>
  <main>
    <h1>Tiny Tapeout 3D GDS viewer</h1>
    <p>Redirecting to the Tiny Tapeout viewer for <code>tinytapeout.oas</code>.</p>
    <p>
      <a class="btn" id="viewer-link" href="https://gds-viewer.tinytapeout.com/">Open 3D viewer</a>
      <a class="btn" href="../">Back to datasheet</a>
      <a class="btn" href="../gds_render.png">gds_render.png</a>
    </p>
    <p><img src="../gds_render.png" alt="Hardened GDS render of Dual-Engine Pin CPU v2"></p>
  </main>
  <script>
    (function () {
      var pdk = "__PDK__";
      var model = new URL("../tinytapeout.oas", location.href).href;
      var url = "https://gds-viewer.tinytapeout.com/?pdk=" + encodeURIComponent(pdk) +
        "&model=" + encodeURIComponent(model);
      var link = document.getElementById("viewer-link");
      if (link) link.href = url;
      location.replace(url);
    })();
  </script>
</body>
</html>
"""


def copy_tree(src: Path, dst: Path) -> None:
    if dst.exists():
        shutil.rmtree(dst)
    shutil.copytree(src, dst)


def assemble(out: Path, gds_dir: Path | None, pdk: str) -> None:
    if out.exists():
        shutil.rmtree(out)
    shutil.copytree(SITE, out)
    assets = out / "assets" / "images"
    assets.mkdir(parents=True, exist_ok=True)
    for name in PNGS:
        src = DOCS_IMAGES / name
        if not src.exists():
            raise SystemExit(f"missing documentation image {src}")
        shutil.copy2(src, assets / name)
    data = build_project_data()
    data_path = out / "data" / "project-data.json"
    data_path.parent.mkdir(parents=True, exist_ok=True)
    payload = json.dumps(data, indent=2) + "\n"
    data_path.write_text(payload, encoding="utf-8")
    site_data = SITE / "data" / "project-data.json"
    site_data.parent.mkdir(parents=True, exist_ok=True)
    site_data.write_text(payload, encoding="utf-8")
    (out / ".nojekyll").write_text("", encoding="utf-8")

    if gds_dir:
        for name in ("tinytapeout.gds", "tinytapeout.oas", "gds_render.png"):
            src = gds_dir / name
            if not src.exists():
                raise SystemExit(f"--gds-dir is missing {name}")
            shutil.copy2(src, out / name)

    viewer = out / "viewer"
    viewer.mkdir(parents=True, exist_ok=True)
    (viewer / "index.html").write_text(VIEWER_HTML.replace("__PDK__", pdk), encoding="utf-8")


def check_links(out: Path) -> list[str]:
    errors: list[str] = []
    for name in PNGS:
        if not (DOCS_IMAGES / name).exists():
            errors.append(f"missing docs/images/{name}")
        if not (out / "assets" / "images" / name).exists():
            errors.append(f"missing _site/assets/images/{name}")

    md_files = [ROOT / "README.md", *sorted((ROOT / "docs").glob("*.md"))]
    img_re = re.compile(r"!\[[^\]]*\]\(([^)]+)\)")
    href_re = re.compile(r'(?:href|src)="([^"]+)"')
    for md in md_files:
        text = md.read_text(encoding="utf-8")
        for rel in img_re.findall(text):
            if rel.startswith("http"):
                continue
            target = (md.parent / rel).resolve()
            if not target.exists():
                errors.append(f"{md.relative_to(ROOT)} missing image {rel}")

    for html in out.rglob("*.html"):
        text = html.read_text(encoding="utf-8")
        for rel in href_re.findall(text):
            if rel.startswith(("http://", "https://", "mailto:", "#", "data:")):
                continue
            target = (html.parent / rel).resolve()
            if rel.endswith("/"):
                target = target / "index.html" if target.is_dir() or not target.exists() else target
            # viewer links to ../tinytapeout.oas which may be absent on docs-only builds
            if rel.endswith(("tinytapeout.oas", "tinytapeout.gds", "gds_render.png")):
                continue
            if not target.exists():
                errors.append(f"{html.relative_to(out)} missing {rel}")
    if not (out / "index.html").exists():
        errors.append("missing _site/index.html")
    if not (out / "viewer" / "index.html").exists():
        errors.append("missing _site/viewer/index.html")
    if not (out / ".nojekyll").exists():
        errors.append("missing _site/.nojekyll")
    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=ROOT / "_site")
    parser.add_argument("--gds-dir", type=Path, default=None)
    parser.add_argument("--pdk", default="ihp-sg13cmos5l")
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()

    assemble(args.out, args.gds_dir, args.pdk)
    if args.check:
        errors = check_links(args.out)
        if errors:
            print("link check failed:")
            for err in errors:
                print(" ", err)
            return 1
        print("link check passed")
    print(f"assembled {args.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
