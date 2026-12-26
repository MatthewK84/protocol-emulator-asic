#!/usr/bin/env python3
"""NASA/JPL Power of Ten audit for src/, toolchain/src/, and hardcaml/.

Python 3 stdlib only. Exit 1 on any unwaived violation or stale waiver.

Line counting (rule R4_LENGTH): a function, task, or always-block is measured
from its header through the matching end. Blank lines and comment-only lines
are ignored; every remaining line counts, including the header and end.

hardcaml/ is scanned when the directory exists and skipped with a note when
it does not.
"""

from __future__ import annotations

import argparse
import os
import re
import sys
from dataclasses import dataclass, field
from typing import Iterable

MAX_BLOCK_LINES = 60
MIN_VERILOG_ASSERTS = 2
MIN_RUST_FILE_CHECKS = 2
NONTRIVIAL_LINES = 10

ISSUE = "https://github.com/MatthewK84/protocol-emulator-asic/issues/18"

# Explicit, auditable exceptions. A waiver is stale if the file is missing or
# the named rule no longer fires on that file (and symbol, when given).
WAIVERS = [
    {
        "file": "src/pe_lane.v",
        "rule": "R4_LENGTH",
        "symbol": "always@243",
        "reason": (
            "Register-file write decode stays in one combinational always so "
            "the single-cycle ISA writeback contract is visible in one place."
        ),
        "issue": ISSUE,
    },
    {
        "file": "src/pe_lane.v",
        "rule": "R4_LENGTH",
        "symbol": "always@331",
        "reason": (
            "The cycle-exact execute case is kept together; splitting it "
            "across files would hide the ISA timing contract."
        ),
        "issue": ISSUE,
    },
    {
        "file": "src/host_loader.v",
        "rule": "R4_LENGTH",
        "symbol": "always@142",
        "reason": (
            "SPI byte counter, command decoder, and response mux share one "
            "bounded host transaction state."
        ),
        "issue": ISSUE,
    },
    {
        "file": "toolchain/src/asm.rs",
        "rule": "R4_LENGTH",
        "symbol": "encode_line",
        "reason": (
            "Mnemonic dispatch is one match over the published ISA; splitting "
            "it would duplicate operand checks across files. Host assembler, "
            "not on-chip runtime."
        ),
        "issue": ISSUE,
    },
    {
        "file": "toolchain/src/sim.rs",
        "rule": "R4_LENGTH",
        "symbol": "do_exec",
        "reason": (
            "Cycle-accurate execute match mirrors pe_lane.v so the simulator "
            "and RTL stay comparable. Host simulator, not on-chip runtime."
        ),
        "issue": ISSUE,
    },
    {
        "file": "src/sram_bb.v",
        "rule": "R8_PREPROC",
        "symbol": "`ifndef SIM",
        "reason": (
            "Black-box SRAM declaration is compiled for synthesis/lint and "
            "skipped when SIM selects the IHP behavioural model."
        ),
        "issue": ISSUE,
    },
    {
        "file": "src/sram_bb.v",
        "rule": "R5_ASSERT_DENSITY",
        "symbol": "RM_IHPSG13_1P_256x16_c2_bm_bist",
        "reason": (
            "Empty black-box stub with no sequential logic; assertions live "
            "in pe_imem.v, which instantiates the macros."
        ),
        "issue": ISSUE,
    },
    {
        "file": "toolchain/src",
        "rule": "R5_ASSERT_DENSITY",
        "symbol": "per-function",
        "reason": (
            "Holzmann asks for two assertions per function. The host "
            "toolchain uses Result/match/bounds checks and cargo test rather "
            "than assert! in every function. File-level sanity density is "
            "enforced; per-function assert density is Partial."
        ),
        "issue": ISSUE,
    },
    {
        "file": "toolchain/src",
        "rule": "R3_HEAP",
        "symbol": "host-cli",
        "reason": (
            "toolchain/ is a host CLI, assembler, and simulator. String, "
            "format!, and to_string allocate on the host. Core images stay "
            "fixed [u16; 256] arrays. This is not an on-chip runtime path."
        ),
        "issue": ISSUE,
    },
]

RULES = (
    "R1_RECURSION",
    "R2_UNBOUNDED_LOOP",
    "R3_HEAP",
    "R4_LENGTH",
    "R5_ASSERT_DENSITY",
    "R8_PREPROC",
    "R_LATCH",
    "R_DELAY",
    "R_IMPLICIT_NET",
    "R_INITIAL",
)

HEAP_FAIL = re.compile(
    r"\b(?:Box::new|Vec::new|Vec::with_capacity|HashMap::new|HashSet::new|"
    r"BTreeMap::new|BTreeSet::new|Rc::new|Arc::new)\b"
)
HEAP_HOST = re.compile(
    r"\b(?:String::new|String::from|to_string|to_owned|format!)\b"
)
SANITY_RUST = re.compile(
    r"assert!|debug_assert!|\bErr\b|ok_or|map_err|\?|\bif\b|\bmatch\b|"
    r"\bwhile\b|\bfor\b"
)
WORD = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")


@dataclass
class Finding:
    file: str
    rule: str
    line: int
    symbol: str
    message: str


@dataclass
class Report:
    findings: list[Finding] = field(default_factory=list)
    notes: list[str] = field(default_factory=list)
    density: list[str] = field(default_factory=list)
    heap_notes: list[str] = field(default_factory=list)


def repo_root_from_script() -> str:
    return os.path.abspath(os.path.join(os.path.dirname(__file__), os.pardir))


def relpath(root: str, path: str) -> str:
    return os.path.relpath(path, root).replace(os.sep, "/")


def read_text(path: str) -> str:
    with open(path, "r", encoding="utf-8") as fh:
        return fh.read()


def strip_verilog(text: str) -> str:
    out: list[str] = []
    i = 0
    n = len(text)
    while i < n:
        if text.startswith("//", i):
            j = text.find("\n", i)
            if j < 0:
                out.append(" " * (n - i))
                break
            out.append(" " * (j - i))
            i = j
            continue
        if text.startswith("/*", i):
            j = text.find("*/", i + 2)
            if j < 0:
                j = n - 2
            chunk = text[i : j + 2]
            out.append("".join("\n" if c == "\n" else " " for c in chunk))
            i = j + 2
            continue
        if text[i] == '"':
            out.append('"')
            i += 1
            while i < n:
                if text[i] == "\\" and i + 1 < n:
                    out.append("  ")
                    i += 2
                    continue
                if text[i] == '"':
                    out.append('"')
                    i += 1
                    break
                out.append("\n" if text[i] == "\n" else " ")
                i += 1
            continue
        out.append(text[i])
        i += 1
    return "".join(out)


def strip_rust(text: str) -> str:
    out: list[str] = []
    i = 0
    n = len(text)
    while i < n:
        if text.startswith("//", i):
            j = text.find("\n", i)
            if j < 0:
                out.append(" " * (n - i))
                break
            out.append(" " * (j - i))
            i = j
            continue
        if text.startswith("/*", i):
            j = text.find("*/", i + 2)
            if j < 0:
                j = n - 2
            chunk = text[i : j + 2]
            out.append("".join("\n" if c == "\n" else " " for c in chunk))
            i = j + 2
            continue
        if text[i] == '"':
            out.append('"')
            i += 1
            while i < n:
                if text[i] == "\\" and i + 1 < n:
                    out.append("  ")
                    i += 2
                    continue
                if text[i] == '"':
                    out.append('"')
                    i += 1
                    break
                out.append("\n" if text[i] == "\n" else " ")
                i += 1
            continue
        if text[i] == "'" and i + 1 < n:
            # char literal or lifetime; blank a short char literal only
            if i + 2 < n and text[i + 2] == "'":
                out.append("'''")
                i += 3
                continue
            if i + 3 < n and text[i + 1] == "\\" and text[i + 3] == "'":
                out.append("' '")
                i += 4
                continue
        out.append(text[i])
        i += 1
    return "".join(out)


def strip_ocaml(text: str) -> str:
    out: list[str] = []
    i = 0
    n = len(text)
    while i < n:
        if text.startswith("(*", i):
            j = text.find("*)", i + 2)
            if j < 0:
                j = n - 2
            chunk = text[i : j + 2]
            out.append("".join("\n" if c == "\n" else " " for c in chunk))
            i = j + 2
            continue
        if text[i] == '"':
            out.append('"')
            i += 1
            while i < n:
                if text[i] == "\\" and i + 1 < n:
                    out.append("  ")
                    i += 2
                    continue
                if text[i] == '"':
                    out.append('"')
                    i += 1
                    break
                out.append("\n" if text[i] == "\n" else " ")
                i += 1
            continue
        out.append(text[i])
        i += 1
    return "".join(out)


def code_line_count(block: str) -> int:
    return sum(1 for line in block.splitlines() if line.strip())


def line_of(text: str, index: int) -> int:
    return text[:index].count("\n") + 1


def mask_formal_regions(text: str) -> str:
    """Blank `ifdef FORMAL ... `endif regions, preserving line structure."""
    lines = text.splitlines(keepends=True)
    out: list[str] = []
    depth = 0
    formal_depth = 0
    for line in lines:
        stripped = line.lstrip()
        if stripped.startswith("`ifdef") or stripped.startswith("`ifndef"):
            depth += 1
            if "`ifdef FORMAL" in stripped or stripped.startswith("`ifdef FORMAL"):
                formal_depth = depth
            if formal_depth:
                out.append("".join("\n" if c == "\n" else " " for c in line))
                continue
        if formal_depth:
            blanked = "".join("\n" if c == "\n" else " " for c in line)
            out.append(blanked)
            if stripped.startswith("`endif"):
                if depth == formal_depth:
                    formal_depth = 0
                depth = max(0, depth - 1)
            elif stripped.startswith("`ifdef") or stripped.startswith("`ifndef"):
                pass
            continue
        if stripped.startswith("`endif"):
            depth = max(0, depth - 1)
        out.append(line)
    return "".join(out)


def verilog_block_end(text: str, start: int) -> int | None:
    m0 = re.search(r"\b(always|function|task)\b", text[start:])
    if not m0:
        return None
    kind = m0.group(1)
    i = start
    depth_begin = 0
    seen_begin = False
    token = re.compile(
        r"\b(begin|end|case|casex|casez|endcase|function|endfunction|task|endtask)\b"
    )
    while True:
        m = token.search(text, i)
        if not m:
            return None
        w = m.group(1)
        if w == "begin":
            depth_begin += 1
            seen_begin = True
        elif w == "end":
            if seen_begin:
                depth_begin -= 1
                if depth_begin == 0 and kind == "always":
                    return m.end()
        elif w in ("endfunction", "endtask") and kind in ("function", "task"):
            return m.end()
        i = m.end()


def iter_verilog_blocks(text: str) -> Iterable[tuple[str, int, str]]:
    for m in re.finditer(r"\b(always|function|task)\b", text):
        end = verilog_block_end(text, m.start())
        if end is None:
            continue
        yield m.group(1), m.start(), text[m.start() : end]


def rust_functions(text: str) -> Iterable[tuple[str, int, str]]:
    for m in re.finditer(r"\bfn\s+([A-Za-z0-9_]+)", text):
        brace = text.find("{", m.end())
        if brace < 0:
            continue
        depth = 0
        j = brace
        while j < len(text):
            if text[j] == "{":
                depth += 1
            elif text[j] == "}":
                depth -= 1
                if depth == 0:
                    j += 1
                    break
            j += 1
        yield m.group(1), m.start(), text[m.start() : j]


def ocaml_lets(text: str) -> Iterable[tuple[str, int, str]]:
    for m in re.finditer(r"\blet\s+(?:rec\s+)?([A-Za-z0-9_]+)", text):
        start = m.start()
        nxt = re.search(r"\nlet\s+", text[m.end() :])
        end = m.end() + nxt.start() if nxt else len(text)
        yield m.group(1), start, text[start:end]


def collect_src_files(root: str) -> tuple[list[str], list[str], list[str], list[str]]:
    src = os.path.join(root, "src")
    v_files: list[str] = []
    vh_files: list[str] = []
    if os.path.isdir(src):
        for name in sorted(os.listdir(src)):
            path = os.path.join(src, name)
            if name.endswith(".v"):
                v_files.append(path)
            elif name.endswith(".vh"):
                vh_files.append(path)
    rs_files: list[str] = []
    tsrc = os.path.join(root, "toolchain", "src")
    if os.path.isdir(tsrc):
        for dirpath, _, filenames in os.walk(tsrc):
            for name in sorted(filenames):
                if name.endswith(".rs"):
                    rs_files.append(os.path.join(dirpath, name))
    hc_files: list[str] = []
    hardcaml = os.path.join(root, "hardcaml")
    if os.path.isdir(hardcaml):
        for dirpath, dirnames, filenames in os.walk(hardcaml):
            dirnames[:] = [d for d in dirnames if d != "_build"]
            for name in sorted(filenames):
                if name.endswith((".ml", ".mli", ".v", ".vh", ".rs")):
                    hc_files.append(os.path.join(dirpath, name))
    return v_files, vh_files, rs_files, hc_files


def add(report: Report, file: str, rule: str, line: int, symbol: str, message: str) -> None:
    report.findings.append(Finding(file, rule, line, symbol, message))


def check_verilog_file(root: str, path: str, report: Report, synthesizable: bool) -> None:
    raw = read_text(path)
    rel = relpath(root, path)
    stripped = strip_verilog(raw)
    synth = mask_formal_regions(stripped) if synthesizable else stripped

    if synthesizable and path.endswith(".v"):
        if "`default_nettype none" not in raw:
            add(
                report,
                rel,
                "R_IMPLICIT_NET",
                1,
                "default_nettype",
                "missing `default_nettype none",
            )

        # Numeric delays (`#10`) and delay controls (`#(...)`) that are not
        # parameter overrides (`modname #(...)`).
        for m in re.finditer(r"#\s*\d", synth):
            add(
                report,
                rel,
                "R_DELAY",
                line_of(raw, m.start()),
                "#delay",
                "unsynthesizable delay control",
            )
        for m in re.finditer(r"#\s*\(", synth):
            prev = synth[: m.start()].rstrip()
            if prev and (prev[-1].isalnum() or prev[-1] in "_)"):
                continue
            add(
                report,
                rel,
                "R_DELAY",
                line_of(raw, m.start()),
                "#delay",
                "unsynthesizable delay control",
            )

        for m in re.finditer(r"\binitial\b", synth):
            add(
                report,
                rel,
                "R_INITIAL",
                line_of(raw, m.start()),
                "initial",
                "initial block in synthesizable src/*.v",
            )

        check_latches(rel, raw, synth, report)
        check_verilog_loops(rel, raw, synth, report)

    check_preproc(rel, raw, path, report)

    for kind, start, block in iter_verilog_blocks(stripped):
        lines = code_line_count(block)
        lineno = line_of(raw, start)
        symbol = f"{kind}@{lineno}"
        if lines > MAX_BLOCK_LINES:
            add(
                report,
                rel,
                "R4_LENGTH",
                lineno,
                symbol,
                f"{kind} is {lines} code lines (limit {MAX_BLOCK_LINES})",
            )

    if synthesizable and path.endswith(".v"):
        asserts = len(re.findall(r"\bassert\b|\$fatal|\$error", stripped))
        mm = re.search(r"\bmodule\s+([A-Za-z0-9_]+)", stripped)
        module = mm.group(1) if mm else "module"
        nontrivial = bool(mm)
        report.density.append(f"{rel}: {asserts} assertion(s) in module {module}")
        if nontrivial and asserts < MIN_VERILOG_ASSERTS:
            add(
                report,
                rel,
                "R5_ASSERT_DENSITY",
                1,
                module,
                f"module has {asserts} assertion(s); need >= {MIN_VERILOG_ASSERTS}",
            )


def check_latches(rel: str, raw: str, synth: str, report: Report) -> None:
    for kind, start, block in iter_verilog_blocks(synth):
        if kind != "always":
            continue
        header = block.split("begin", 1)[0]
        if not re.search(r"@\s*\(\s*\*\s*\)|@\s*\*", header):
            continue
        body = block
        assigns = re.findall(r"\b([A-Za-z_][A-Za-z0-9_]*)\s*(?:<=|=(?!=))", body)
        if not assigns:
            continue
        first_if = re.search(r"\bif\b|\bcase\b", body)
        if not first_if:
            continue
        prefix = body[: first_if.start()]
        defaulted = set(re.findall(r"\b([A-Za-z_][A-Za-z0-9_]*)\s*=(?!=)", prefix))
        missing = [name for name in dict.fromkeys(assigns) if name not in defaulted]
        has_else = bool(re.search(r"\belse\b", body))
        has_default = bool(re.search(r"\bdefault\b", body))
        if missing and not has_else and not has_default:
            add(
                report,
                rel,
                "R_LATCH",
                line_of(raw, start),
                f"always@{line_of(raw, start)}",
                "combinational always may infer a latch (no default assignment "
                "and no else/default)",
            )


def check_verilog_loops(rel: str, raw: str, synth: str, report: Report) -> None:
    for m in re.finditer(r"\bforever\b", synth):
        add(
            report,
            rel,
            "R2_UNBOUNDED_LOOP",
            line_of(raw, m.start()),
            "forever",
            "forever loop is unbounded",
        )
    for m in re.finditer(r"\bwhile\s*\(\s*(?:1|true)\s*\)", synth, re.I):
        add(
            report,
            rel,
            "R2_UNBOUNDED_LOOP",
            line_of(raw, m.start()),
            "while(1)",
            "while(1)/while(true) is unbounded",
        )
    for m in re.finditer(r"\bfor\s*\((.*?)\)", synth, re.S):
        header = m.group(1)
        if not re.search(r"[<>]=?", header):
            add(
                report,
                rel,
                "R2_UNBOUNDED_LOOP",
                line_of(raw, m.start()),
                "for",
                "for loop lacks an explicit comparison bound",
            )


def check_preproc(rel: str, raw: str, path: str, report: Report) -> None:
    base = os.path.basename(path)
    if base in ("pe_isa.vh", "pe_host.vh"):
        return
    stripped = strip_verilog(raw)
    # Reconstruct directive lines from original so `ifdef names survive.
    lines = raw.splitlines()
    stripped_lines = stripped.splitlines()
    ifdef_stack: list[str] = []
    for idx, (orig, code) in enumerate(zip(lines, stripped_lines), start=1):
        if not code.strip().startswith("`"):
            # still look at original if comments were stripped to spaces
            probe = orig.strip()
        else:
            probe = orig.strip()
        if probe.startswith("`define"):
            add(
                report,
                rel,
                "R8_PREPROC",
                idx,
                "`define",
                "`define outside pe_isa.vh / pe_host.vh",
            )
        if probe.startswith("`ifdef") or probe.startswith("`ifndef"):
            name = probe.split()[1] if len(probe.split()) > 1 else ""
            ifdef_stack.append(name)
            if name == "FORMAL" and probe.startswith("`ifdef"):
                continue
            # include guards: `ifndef FOO / `define FOO
            if probe.startswith("`ifndef") and idx < len(lines):
                nxt = lines[idx].strip() if idx < len(lines) else ""
                if nxt.startswith("`define") and name and name in nxt:
                    continue
            add(
                report,
                rel,
                "R8_PREPROC",
                idx,
                probe.split()[0] + ((" " + name) if name else ""),
                "conditional compilation outside include guards / FORMAL",
            )
        elif probe.startswith("`endif"):
            if ifdef_stack:
                ifdef_stack.pop()


def rust_loop_findings(rel: str, raw: str, stripped: str, report: Report) -> None:
    for m in re.finditer(r"\bloop\s*\{", stripped):
        add(
            report,
            rel,
            "R2_UNBOUNDED_LOOP",
            line_of(raw, m.start()),
            "loop",
            "loop { } is unbounded",
        )
    for m in re.finditer(r"\bwhile\s+true\b|\bwhile\s*\(\s*true\s*\)|\bwhile\s*\(\s*1\s*\)", stripped):
        add(
            report,
            rel,
            "R2_UNBOUNDED_LOOP",
            line_of(raw, m.start()),
            "while true",
            "while true / while(1) is unbounded",
        )
    for name, start, block in rust_functions(stripped):
        for m in re.finditer(r"\bfor\s+[^{]+?\s+in\s+([^\{]+)\{", block):
            expr = m.group(1).strip()
            if "repeat" in expr:
                add(
                    report,
                    rel,
                    "R2_UNBOUNDED_LOOP",
                    line_of(raw, start + m.start()),
                    name,
                    "for over repeat() is unbounded",
                )
                continue
            if ".." in expr:
                continue
            caps = re.search(
                r"MAX_|IMEM_|FIFO_|DEPTH|cycles|nlab|\bused\b|\.len\(\)|1024|256",
                block,
            )
            if not caps:
                add(
                    report,
                    rel,
                    "R2_UNBOUNDED_LOOP",
                    line_of(raw, start + m.start()),
                    name,
                    "for loop lacks an explicit bound or cap in the same function",
                )


def check_rust_file(root: str, path: str, report: Report) -> None:
    raw = read_text(path)
    rel = relpath(root, path)
    stripped = strip_rust(raw)

    rust_loop_findings(rel, raw, stripped, report)

    for name, start, block in rust_functions(stripped):
        body = block[block.find("{") + 1 :] if "{" in block else block
        if re.search(r"\b" + re.escape(name) + r"\s*\(", body):
            add(
                report,
                rel,
                "R1_RECURSION",
                line_of(raw, start),
                name,
                f"direct self-call of {name}",
            )
        lines = code_line_count(block)
        if lines > MAX_BLOCK_LINES:
            add(
                report,
                rel,
                "R4_LENGTH",
                line_of(raw, start),
                name,
                f"function {name} is {lines} code lines (limit {MAX_BLOCK_LINES})",
            )
        checks = len(SANITY_RUST.findall(block))
        report.density.append(
            f"{rel}:{line_of(raw, start)} {name}: {checks} sanity check(s), "
            f"{lines} code lines"
        )

    file_checks = len(SANITY_RUST.findall(stripped))
    fn_count = len(list(rust_functions(stripped)))
    if fn_count and file_checks < MIN_RUST_FILE_CHECKS:
        add(
            report,
            rel,
            "R5_ASSERT_DENSITY",
            1,
            os.path.basename(path),
            f"file has {file_checks} sanity check(s); need >= {MIN_RUST_FILE_CHECKS}",
        )

    # Per-function Holzmann density is reported and covered by the toolchain
    # waiver rather than failing every host function that uses Result.
    short = 0
    nontrivial = 0
    for name, start, block in rust_functions(stripped):
        if code_line_count(block) < NONTRIVIAL_LINES:
            continue
        nontrivial += 1
        if len(re.findall(r"assert!|debug_assert!", block)) < 2:
            short += 1
    if nontrivial and short:
        add(
            report,
            "toolchain/src",
            "R5_ASSERT_DENSITY",
            1,
            "per-function",
            f"{short} non-trivial function(s) in {rel} have fewer than 2 assert!/"
            "debug_assert! checks",
        )

    for m in HEAP_FAIL.finditer(stripped):
        add(
            report,
            rel,
            "R3_HEAP",
            line_of(raw, m.start()),
            m.group(0),
            f"heap allocation pattern {m.group(0)}",
        )
    host_hits = HEAP_HOST.findall(stripped)
    if host_hits:
        report.heap_notes.append(
            f"{rel}: host String/format allocations ({len(host_hits)}); "
            "toolchain is a host CLI, not an on-chip runtime"
        )
        add(
            report,
            "toolchain/src",
            "R3_HEAP",
            1,
            "host-cli",
            "host CLI uses String/format! allocations",
        )


def check_hardcaml_file(root: str, path: str, report: Report) -> None:
    raw = read_text(path)
    rel = relpath(root, path)
    if path.endswith(".rs"):
        check_rust_file(root, path, report)
        return
    if path.endswith((".v", ".vh")):
        check_verilog_file(root, path, report, synthesizable=path.endswith(".v"))
        return
    stripped = strip_ocaml(raw)
    if re.search(r"\bwhile\s+true\b|\bfor\s+\w+\s*=\s*.*\bto\s+\w+\s+do\b", stripped):
        # OCaml for-to is bounded; while true is not.
        pass
    for m in re.finditer(r"\bwhile\s+true\b", stripped):
        add(
            report,
            rel,
            "R2_UNBOUNDED_LOOP",
            line_of(raw, m.start()),
            "while true",
            "while true is unbounded",
        )
    for name, start, block in ocaml_lets(stripped):
        lines = code_line_count(block)
        if lines > MAX_BLOCK_LINES:
            add(
                report,
                rel,
                "R4_LENGTH",
                line_of(raw, start),
                name,
                f"let {name} is {lines} code lines (limit {MAX_BLOCK_LINES})",
            )
        if re.search(r"\blet\s+rec\s+" + re.escape(name) + r"\b", block) and re.search(
            r"\b" + re.escape(name) + r"\b", block[block.find("=") + 1 :]
        ):
            add(
                report,
                rel,
                "R1_RECURSION",
                line_of(raw, start),
                name,
                f"recursive let rec {name}",
            )


def waiver_matches(waiver: dict, finding: Finding) -> bool:
    if waiver.get("rule") != finding.rule:
        return False
    wfile = waiver.get("file", "")
    if finding.file != wfile and not finding.file.startswith(wfile.rstrip("/") + "/"):
        if wfile != finding.file:
            return False
    symbol = waiver.get("symbol")
    if symbol and symbol != finding.symbol:
        return False
    return True


def apply_waivers(
    root: str, findings: list[Finding], waivers: list[dict]
) -> tuple[list[Finding], list[str]]:
    stale: list[str] = []
    used = [False] * len(waivers)
    remaining: list[Finding] = []
    for finding in findings:
        waived = False
        for i, waiver in enumerate(waivers):
            if waiver_matches(waiver, finding):
                used[i] = True
                waived = True
                break
        if not waived:
            remaining.append(finding)
    for i, waiver in enumerate(waivers):
        wfile = waiver.get("file", "")
        rule = waiver.get("rule", "")
        path = os.path.join(root, wfile)
        exists = os.path.exists(path)
        if not exists:
            stale.append(
                f"stale waiver: {wfile} rule {rule} points to a missing file"
            )
            continue
        if rule not in RULES:
            stale.append(f"stale waiver: {wfile} names unknown rule {rule}")
            continue
        if not used[i]:
            stale.append(
                f"stale waiver: {wfile} rule {rule} symbol "
                f"{waiver.get('symbol', '*')} no longer fires"
            )
    return remaining, stale


def audit(root: str, waivers: list[dict] | None = None) -> tuple[int, Report, list[Finding], list[str]]:
    if waivers is None:
        waivers = WAIVERS
    report = Report()
    v_files, vh_files, rs_files, hc_files = collect_src_files(root)

    for path in v_files:
        check_verilog_file(root, path, report, synthesizable=True)
    for path in vh_files:
        check_verilog_file(root, path, report, synthesizable=False)

    hardcaml = os.path.join(root, "hardcaml")
    if os.path.isdir(hardcaml):
        report.notes.append(f"scanning hardcaml/ ({len(hc_files)} file(s))")
        for path in hc_files:
            check_hardcaml_file(root, path, report)
    else:
        report.notes.append("hardcaml/ is absent; skipped (will scan automatically once created)")

    for path in rs_files:
        check_rust_file(root, path, report)

    remaining, stale = apply_waivers(root, report.findings, waivers)
    rc = 1 if remaining or stale else 0
    return rc, report, remaining, stale


def print_report(
    report: Report, remaining: list[Finding], stale: list[str], waivers: list[dict]
) -> None:
    print("Power of Ten audit")
    print(f"Line count: code lines only (blank/comment lines ignored); limit {MAX_BLOCK_LINES}")
    for note in report.notes:
        print(f"NOTE: {note}")
    print("Assertion / sanity density:")
    for row in report.density:
        print(f"  {row}")
    if report.heap_notes:
        print("Heap notes (host toolchain):")
        for row in report.heap_notes:
            print(f"  {row}")
    print(f"Documented waivers: {len(waivers)}")
    for waiver in waivers:
        print(
            f"  WAIVER {waiver['file']} {waiver['rule']} "
            f"{waiver.get('symbol', '*')}: {waiver['reason']}"
        )
    if remaining:
        print("Unwaived violations:")
        for finding in remaining:
            print(
                f"  {finding.file}:{finding.line} {finding.rule} "
                f"{finding.symbol}: {finding.message}"
            )
    if stale:
        print("Stale waivers:")
        for row in stale:
            print(f"  {row}")
    if not remaining and not stale:
        print("PASS: no unwaived violations")
    else:
        print("FAIL")


def selftest() -> int:
    # Minimal in-process checks; full fixtures live in the unittest module.
    sample = "always @(*) begin\n  y = a;\nend\n"
    blocks = list(iter_verilog_blocks(strip_verilog(sample)))
    if len(blocks) != 1:
        print("selftest failed: always-block parse", file=sys.stderr)
        return 1
    print("selftest PASS")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="NASA/JPL Power of Ten audit")
    parser.add_argument("--root", default=repo_root_from_script())
    parser.add_argument("--selftest", action="store_true")
    args = parser.parse_args(argv)
    if args.selftest:
        return selftest()
    rc, report, remaining, stale = audit(os.path.abspath(args.root), WAIVERS)
    print_report(report, remaining, stale, WAIVERS)
    return rc


if __name__ == "__main__":
    sys.exit(main())
