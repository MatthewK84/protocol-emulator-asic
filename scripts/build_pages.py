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
    "pe_imem.v": "Two 256x16 SRAM macros. Falling-edge address registers.",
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
    "i2c_400k_note.s": "I2C 400 kHz delay template",
    "crc_frame.s": "Host-configured CRC over one byte",
    "cross_trigger.s": "Lane 0 sets trigger 0; lane 1 waits and timestamps",
    "cutthru_tx.s": "Cut-through TX, four identical frames",
    "cutthru_rx.s": "Cut-through RX started by trigger 0",
    "cutthru_loop.s": "Dual-lane cut-through loopback",
    "cutthru_fwd.s": "Pin-forward sample after trigger 0",
    "cutthru_xt.s": "Cross-lane cut-through trigger to lane 1 P0",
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

    return {
        "generated_from": [
            "info.yaml",
            "src/pe_isa.vh",
            "src/pe_host.vh",
            "programs/*.s",
            "src/*.v line counts",
            "verified 63b42d5 metrics, workflow run 51652944603",
        ],
        "project": info["project"],
        "top_module": info["project"].get("top_module"),
        "clock_hz": int(info["project"].get("clock_hz", "33333333")),
        "clock_period_ns": 30.0,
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
        "metrics_075cc91": {
            "commit": "075cc919eb1587b0f8431121b0465ba2c1665390",
            "run": "51626418068",
            "note": "Baseline recorded in docs/verification.md before PR #21",
            "fmax_slow_mhz": 72.6329,
            "fmax_typ_mhz": 116.2226,
            "fmax_fast_mhz": 177.9922,
            "setup_slack_slow_ns": 2.131613,
            "hold_slack_fast_ns": 0.114218,
            "gl_tests": "TESTS=11 PASS=11 FAIL=0 SKIP=0",
            "max_slew": 24,
            "max_cap": 4,
            "power_w": "3.42e-03",
            "vpwr_avg_irdrop_v": "6.73e-06",
            "vpwr_worst_irdrop_v": "1.03e-04",
            "vgnd_avg_irdrop_v": "6.16e-06",
            "vgnd_worst_irdrop_v": "8.98e-05",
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
            {"status": "WARN", "item": "GeneratePDN PSM-0038", "detail": "Unconnected VPWR shape at (2.880um, 135.860um)-(1721.280um, 136.300um) Metal1, plus 1000 similar warnings. Early PDN check, superseded by post-PSM-view IR-drop."},
            {"status": "WARN", "item": "GeneratePDN PSM-0039", "detail": "Unconnected instance u_core.u_imem.sram0/VDD! at (121.760um, 95.152um), plus 3 similar warnings."},
            {"status": "WARN", "item": "GeneratePDN PSM-0069", "detail": "Grid check for VPWR failed, plus 4 similar warnings. Later IR-drop after Project.SramPsmView reported all VPWR and VGND shapes connected."},
            {"status": "WARN", "item": "GRT-0281 clk fanout", "detail": "Net clk has a large fanout of 1068 terminals."},
            {"status": "WARN", "item": "PowerGridViolations", "detail": "13971 power grid violations reported by OpenROAD PSM. Checker text says these may be ignored if LVS passes."},
            {"status": "WARN", "item": "CTS-0041", "detail": "Net net1888 has 1 sink, plus 29 similar warnings."},
            {"status": "WARN", "item": "DRT-0349", "detail": "LEF58_ENCLOSURE with no CUTCLASS is not supported. Skipping for layer Cont, plus 13 similar warnings."},
            {"status": "WARN", "item": "WireLength threshold", "detail": "Threshold for long wires is not set. The checker was skipped."},
            {"status": "WARN", "item": "VSRC_LOC_FILES unset", "detail": "IR-drop analysis may be inaccurate. Log says the warning may be ignored when the design is not a top-level chip integration."},
            {"status": "WARN", "item": "44 Magic illegal overlaps", "detail": "ERROR_ON_ILLEGAL_OVERLAPS is 0."},
            {"status": "WARN", "item": "MaxSlew", "detail": "10 violators on nom_slow_1p08V_125C only."},
            {"status": "WARN", "item": "MaxCap", "detail": "3 violators on all three corners."},
            {"status": "WARN", "item": "KLayout DRC count", "detail": "klayout__drc_error__count not reported because KLayout.DRC was skipped. Precheck supplied the KLayout DRC result."},
            {"status": "WARN", "item": "Magic DRC count", "detail": "magic__drc_error__count not reported because Magic.DRC was skipped."},
        ],
        "roadmap_open": [
            {"id": 3, "cat": ["Framing"], "labels": "framing-latency, protocols, priority-high", "title": "[Framing] Streaming programmable CRC/LFSR check and append on the frame path"},
            {"id": 4, "cat": ["Framing"], "labels": "framing-latency, protocols, priority-high", "title": "[Framing] Fixed-offset binary wire-format framing/parsing demo with cycle timestamps"},
            {"id": 5, "cat": ["Framing", "Verification"], "labels": "framing-latency, verification, priority-high", "title": "[Framing] Deterministic cycle-by-cycle jitter and latency benchmark harness"},
            {"id": 6, "cat": ["Hardcaml"], "labels": "hardcaml-equiv, priority-high", "title": "[Hardcaml] Independent OCaml/Hardcaml reference model of Dual-Engine Pin CPU v2"},
            {"id": 7, "cat": ["Hardcaml", "Verification"], "labels": "hardcaml-equiv, verification, priority-high", "title": "[Hardcaml] Cycle-by-cycle Hardcaml vs Power-of-Ten Verilog differential co-simulation"},
            {"id": 8, "cat": ["Hardcaml", "Verification"], "labels": "hardcaml-equiv, verification, priority-high", "title": "[Hardcaml] Formal equivalence checking (Yosys equiv_make / eqy / SymbiYosys) between Hardcaml and Verilog"},
            {"id": 9, "cat": ["Verification"], "labels": "hardcaml-equiv, verification", "title": "[Verification] Constrained-random protocol and instruction fuzzer with seed replay and coverage"},
            {"id": 10, "cat": ["Verification", "Power of Ten"], "labels": "verification, power-of-ten", "title": "[Verification] Upgrade formal proofs beyond BMC depth 20 to k-induction and full property suite"},
            {"id": 11, "cat": ["Silicon"], "labels": "framing-latency, silicon-gds", "title": "[Silicon] Pipeline half-cycle SRAM fetch path to push timing from 33.3 MHz toward 60 MHz"},
            {"id": 13, "cat": ["Protocols"], "labels": "protocols", "title": "[Protocols] Low-speed USB 1.5 Mbps program (NRZI, bit-stuffing, SE0, CRC-5/CRC-16)"},
            {"id": 14, "cat": ["Protocols", "Framing"], "labels": "framing-latency, protocols", "title": "[Protocols] 10BASE-T Ethernet 10 Mbps TX/RX program (Manchester, preamble/SFD, CRC-32)"},
            {"id": 15, "cat": ["Protocols"], "labels": "protocols", "title": "[Protocols] JTAG/SWD debug-probe example program"},
            {"id": 16, "cat": ["FPGA/Bench", "Verification"], "labels": "verification, fpga-bench", "title": "[FPGA Bench] Zybo Z7-20 (XC7Z020-1CLG400C) synthesis script and loopback harness"},
            {"id": 17, "cat": ["FPGA/Bench", "Protocols"], "labels": "protocols, fpga-bench", "title": "[Hardware] RP2350 demo-board host reload script and external Pmod schematic/BOM"},
            {"id": 18, "cat": ["Power of Ten", "Verification"], "labels": "verification, power-of-ten", "title": "[Power of Ten] Automated NASA/JPL Power of Ten audit gate in CI"},
            {"id": 19, "cat": ["Submission"], "labels": "submission, priority-high", "title": "[Submission] Final Jane Street ASIC competition submission package (due Jan 18, 2027 11:59pm AoE)"},
        ],
        "roadmap_done": [
            {"id": "PR #1", "title": "Dual-Engine Pin CPU v2 protocol emulator", "status": "MERGED"},
            {"id": "PR #20 / #12", "title": "Record verified 075cc91 GDS metrics", "status": "MERGED"},
            {"id": "PR #21 / #2", "title": "Cut-through framing latency", "status": "MERGED"},
            {"id": "main 63b42d5", "title": "Verified GDS, precheck, 16/16 GL, zero-jitter cut-through", "status": "PASS"},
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
