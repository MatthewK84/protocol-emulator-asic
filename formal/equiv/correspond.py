#!/usr/bin/env python3
"""Unbounded sequential equivalence by register correspondence.

`equiv_induct` pairs registers by name. Hardcaml emits most registers without a
name, so it cannot pair them in the larger modules. ABC finds the pairs itself:
`scorr` simulates both designs, guesses which signals are equal, and keeps the
guesses that hold by induction. `pdr` then decides what is left. Either gives a
proof for runs of any length, or a counterexample.

Two things need care:

* Power-up. A separate three-valued simulation shows that one clock of reset puts
  every register in a known state, whatever it held before. The proof starts there.
* The memories. They are cut out of both sides, one byte column at a time. Both get
  the same arbitrary read data, and every write and read request must match. Memories
  that start with the same contents then stay the same and return the same data. The
  columns pair up in name order. A wrong pairing can only make the proof fail.
"""

from __future__ import annotations

import json
import re
import subprocess
from dataclasses import dataclass
from pathlib import Path
from typing import Any

ABC_SCRIPT: str = "scorr -F 2; write_aiger swept.aig; pdr -T 120"
TIMEOUT_S: int = 300
BYTE: int = 8
ADDR: int = 8
UNKNOWN: int = 2


class ToolError(RuntimeError):
    """A tool failed, or a design has a shape this file does not handle."""


@dataclass
class Column:
    """One byte column of a cut-out memory: the port names of its two requests."""

    write: tuple[str, str, str]
    read: tuple[str, str, str]


def yosys(script: Path, body: str) -> None:
    script.write_text(body, encoding="utf-8")
    done = subprocess.run(["yosys", "-q", "-s", str(script)], text=True, capture_output=True, timeout=TIMEOUT_S)
    if done.returncode != 0:
        raise ToolError(f"{script.name}: {(done.stdout + done.stderr).strip()[-400:]}")


def load_side(read_cmd: str, top: str, name: str, work: Path) -> dict[str, Any]:
    out: Path = work / f"{name}.json"
    yosys(
        work / f"{name}.ys",
        f"{read_cmd}\nhierarchy -top {top}\nproc; flatten; opt -full\n"
        f"memory -nomap; opt -full\nrename {top} {name}\nwrite_json {out}\n",
    )
    return json.loads(out.read_text(encoding="utf-8"))


def add_port(module: dict[str, Any], name: str, direction: str, bits: list[Any]) -> str:
    module["ports"][name] = {"direction": direction, "bits": bits}
    module["netnames"][name] = {"hide_name": 0, "bits": bits, "attributes": {}}
    return name


def cut_one(module: dict[str, Any], name: str, prefix: str) -> list[Column]:
    cell: dict[str, Any] = module["cells"].pop(name)
    params: dict[str, str] = cell["parameters"]
    nets: dict[str, list[Any]] = cell["connections"]
    ports: tuple[int, int] = (int(params["WR_PORTS"], 2), int(params["RD_PORTS"], 2))
    if ports != (1, 1) or "0" in params["RD_CLK_ENABLE"]:
        raise ToolError(f"memory {name}: expected one write port and one clocked read port")
    if len(nets["WR_ADDR"]) != ADDR or len(nets["WR_DATA"]) % BYTE != 0:
        raise ToolError(f"memory {name}: expected 256 words of whole bytes")
    columns: list[Column] = []
    for low in range(0, len(nets["WR_DATA"]), BYTE):
        lane = slice(low, low + BYTE)
        if len(set(map(str, nets["WR_EN"][lane]))) != 1:
            raise ToolError(f"memory {name}: expected whole-byte writes")
        tag: str = f"{prefix}_b{low // BYTE}"
        columns.append(
            Column(
                (
                    add_port(module, f"{tag}_we", "output", nets["WR_EN"][low : low + 1]),
                    add_port(module, f"{tag}_wa", "output", nets["WR_ADDR"]),
                    add_port(module, f"{tag}_wd", "output", nets["WR_DATA"][lane]),
                ),
                (
                    add_port(module, f"{tag}_re", "output", nets["RD_EN"]),
                    add_port(module, f"{tag}_ra", "output", nets["RD_ADDR"]),
                    add_port(module, f"{tag}_rd", "input", nets["RD_DATA"][lane]),
                ),
            )
        )
    return columns


def cut_memories(design: dict[str, Any], name: str) -> list[Column]:
    """Turn each writable memory into ports. ROMs stay: they are plain logic."""
    module: dict[str, Any] = design["modules"][name]
    found: list[str] = [
        cell
        for cell, body in module["cells"].items()
        if body["type"] == "$mem_v2" and int(body["parameters"]["WR_PORTS"], 2) > 0
    ]
    return [column for i, cell in enumerate(sorted(found)) for column in cut_one(module, cell, f"mem{i}")]


def widths(design: dict[str, Any], name: str, direction: str) -> dict[str, int]:
    ports: dict[str, Any] = design["modules"][name]["ports"]
    return {
        port: len(body["bits"])
        for port, body in ports.items()
        if body["direction"] == direction and not re.match(r"mem\d+_", port)
    }


def request_checks(gold: list[Column], gate: list[Column]) -> tuple[list[str], list[tuple[str, str]]]:
    """Every request of a gold column must match its gate column on every clock."""
    if len(gold) != len(gate):
        raise ToolError(f"memories do not line up: {len(gold)} gold and {len(gate)} gate byte columns")
    checks: list[str] = []
    for left, right in zip(gold, gate):
        g_we, g_wa, g_wd = (f"a_{port}" for port in left.write)
        we, wa, wd = (f"b_{port}" for port in right.write)
        checks += [f"{g_we} != {we}", f"{we} && ({g_wa} != {wa} || {g_wd} != {wd})"]
        g_re, g_ra = (f"a_{port}" for port in left.read[:2])
        re_, ra = (f"b_{port}" for port in right.read[:2])
        checks += [f"{g_re} != {re_}", f"{re_} && {g_ra} != {ra}"]
    return checks, [(left.read[2], right.read[2]) for left, right in zip(gold, gate)]


def instance(name: str, prefix: str, inputs: dict[str, int], outputs: list[str], data: dict[str, str]) -> str:
    links: list[str] = [f".{port}({'rst_n && started' if port == 'rst_n' else port})" for port in inputs]
    links += [f".{port}({prefix}_{port})" for port in outputs]
    links += [f".{port}({wire})" for port, wire in data.items()]
    return f"  {name} u_{name} ({', '.join(links)});\n"


def wrapper(gold: dict[str, Any], gate: dict[str, Any]) -> str:
    """Both designs on the same inputs, held in reset for the first clock."""
    mem_gold: list[Column] = cut_memories(gold, "gold")
    mem_gate: list[Column] = cut_memories(gate, "gate")
    inputs: dict[str, int] = widths(gold, "gold", "input")
    outputs: dict[str, int] = widths(gold, "gold", "output")
    if inputs != widths(gate, "gate", "input") or outputs != widths(gate, "gate", "output"):
        raise ToolError("the two designs have different ports")
    checks, pairs = request_checks(mem_gold, mem_gate)
    text: str = "module top (\n"
    text += "".join(f"  input wire [{width - 1}:0] {port},\n" for port, width in inputs.items())
    text += "".join(f"  input wire [{BYTE - 1}:0] rdata{i},\n" for i in range(len(pairs)))
    text += "  output wire bad\n);\n  reg started = 1'b0;\n  always @(posedge clk) started <= 1'b1;\n"
    for prefix, design, name in (("a", gold, "gold"), ("b", gate, "gate")):
        body: dict[str, Any] = design["modules"][name]["ports"]
        outs: dict[str, int] = {p: len(b["bits"]) for p, b in body.items() if b["direction"] == "output"}
        text += "".join(f"  wire [{width - 1}:0] {prefix}_{port};\n" for port, width in outs.items())
        side: int = 0 if prefix == "a" else 1
        data: dict[str, str] = {pair[side]: f"rdata{i}" for i, pair in enumerate(pairs)}
        text += instance(name, prefix, inputs, list(outs), data)
    checks += [f"a_{port} != b_{port}" for port in outputs]
    # Outputs before the first reset clock are power-up garbage on both sides.
    return text + "  assign bad = started && (" + " ||\n    ".join(f"({c})" for c in checks) + ");\nendmodule\n"


def build_aiger(work: Path, gold: dict[str, Any], gate: dict[str, Any]) -> None:
    (work / "top.v").write_text(wrapper(gold, gate), encoding="utf-8")
    for name, design in (("gold", gold), ("gate", gate)):
        (work / f"{name}_cut.json").write_text(json.dumps(design), encoding="utf-8")
    yosys(
        work / "aiger.ys",
        f"read_json {work}/gold_cut.json\nread_json {work}/gate_cut.json\nread_verilog {work}/top.v\n"
        "hierarchy -top top\nproc; flatten; opt -full\nmemory_map; opt -full\ntechmap; opt -fast\n"
        "setundef -undriven -zero\nsetundef -zero -init\ndffunmap\ntechmap\nabc -g AND -fast\nopt_clean\n"
        f"write_aiger -zinit {work}/top.aig\nwrite_aiger -ascii -symbols -zinit {work}/top.aag\n",
    )


def unreset_registers(aag: Path) -> int:
    """Registers still unknown after one reset clock from an unknown state."""
    lines: list[str] = aag.read_text(encoding="utf-8").splitlines()
    _, n_in, n_latch, n_out, n_and = (int(token) for token in lines[0].split()[1:6])
    symbols: list[str] = lines[1 + n_in + n_latch + n_out + n_and :]
    rst: list[int] = [int(s.split()[0][1:]) for s in symbols if re.match(r"i\d+ rst_n(\[0\])?$", s)]
    if len(rst) != 1:
        raise ToolError("cannot find rst_n in the AIGER symbols")
    value: dict[int, int] = {0: 0}
    for index in range(n_in):
        value[int(lines[1 + index]) >> 1] = 0 if index == rst[0] else UNKNOWN
    latches: list[list[int]] = [[int(t) for t in line.split()[:2]] for line in lines[1 + n_in : 1 + n_in + n_latch]]
    for latch, _ in latches:
        value[latch >> 1] = UNKNOWN

    def read(literal: int) -> int:
        bit: int = value[literal >> 1]
        return bit if bit == UNKNOWN else bit ^ (literal & 1)

    first_and: int = 1 + n_in + n_latch + n_out
    for line in lines[first_and : first_and + n_and]:
        target, left, right = (int(token) for token in line.split())
        a, b = read(left), read(right)
        value[target >> 1] = 0 if 0 in (a, b) else (UNKNOWN if UNKNOWN in (a, b) else 1)
    return sum(read(following) == UNKNOWN for _, following in latches)


def swept_to_zero(aig: Path) -> bool:
    """True if scorr alone reduced the miter output to constant 0, so no output can differ.

    `pdr` has nothing left to do then, and what it prints depends on the ABC version.
    """
    if not aig.exists():
        return False
    lines: list[bytes] = aig.read_bytes().splitlines()
    header: list[bytes] = lines[0].split() if lines else []
    if len(header) < 6 or header[0] != b"aig":
        raise ToolError(f"{aig.name}: not an AIGER file")
    latches, outputs, ands = (int(token) for token in header[3:6])
    return (latches, outputs, ands) == (0, 1, 0) and lines[1:2] == [b"0"]


def decide(work: Path) -> tuple[bool | None, str]:
    """True if proved, False with a counterexample, None if ABC ran out of time."""
    swept: Path = work / "swept.aig"
    swept.unlink(missing_ok=True)
    done = subprocess.run(
        ["yosys-abc", "-c", f"read top.aig; {ABC_SCRIPT}"],
        text=True, capture_output=True, timeout=TIMEOUT_S, cwd=work,
    )
    (work / "abc.log").write_text(done.stdout + done.stderr, encoding="utf-8")
    if done.returncode == 0 and swept_to_zero(swept):
        return True, "scorr"
    if "Property proved" in done.stdout:
        return True, "scorr + pdr"
    failed = re.search(r"asserted in frame (\d+)", done.stdout)
    if failed is not None:
        return False, f"counterexample at clock {failed.group(1)}"
    return None, "scorr + pdr did not finish"


def prove(gold_read: str, gate_read: str, top: str, work: Path) -> tuple[bool | None, str]:
    work.mkdir(parents=True, exist_ok=True)
    build_aiger(work, load_side(gold_read, top, "gold", work), load_side(gate_read, top, "gate", work))
    loose: int = unreset_registers(work / "top.aag")
    if loose > 0:
        return None, f"{loose} registers are unknown after reset"
    return decide(work)
