#!/usr/bin/env python3
"""Unit tests for scripts/power_of_ten_audit.py."""

from __future__ import annotations

import importlib.util
import os
import sys
import tempfile
import unittest
from pathlib import Path

SPEC = importlib.util.spec_from_file_location(
    "power_of_ten_audit",
    Path(__file__).resolve().parent / "power_of_ten_audit.py",
)
audit_mod = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
sys.modules[SPEC.name] = audit_mod
SPEC.loader.exec_module(audit_mod)


def write(root: str, rel: str, text: str) -> None:
    path = os.path.join(root, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(text)


CLEAN_V = """\
`default_nettype none
module clean_mod (
    input  wire clk,
    input  wire rst_n,
    output reg  q
);
  always @(posedge clk) begin
    if (!rst_n) q <= 1'b0;
    else q <= 1'b1;
  end
`ifdef FORMAL
  always @(posedge clk) begin
    assert (q == 1'b0 || q == 1'b1);
    if (!rst_n) assert (q == 1'b0);
  end
`endif
endmodule
"""

CLEAN_RS = """\
pub fn add_one(x: u8) -> Result<u8, u8> {
    if x == 255 {
        return Err(x);
    }
    Ok(x + 1)
}

pub fn cap_loop(n: u8) -> u8 {
    let mut i = 0u8;
    while i < n && i < 16 {
        i += 1;
    }
    i
}
"""


class PowerOfTenAuditTests(unittest.TestCase):
    def run_audit(self, root: str, waivers=None):
        return audit_mod.audit(root, [] if waivers is None else waivers)

    def test_clean_fixture_passes(self):
        with tempfile.TemporaryDirectory() as root:
            write(root, "src/clean_mod.v", CLEAN_V)
            write(root, "toolchain/src/lib.rs", CLEAN_RS)
            rc, _report, remaining, stale = self.run_audit(root)
            self.assertEqual(remaining, [])
            self.assertEqual(stale, [])
            self.assertEqual(rc, 0)

    def test_delay_fails(self):
        with tempfile.TemporaryDirectory() as root:
            write(
                root,
                "src/delay_mod.v",
                CLEAN_V.replace("q <= 1'b1;", "q <= #10 1'b1;"),
            )
            write(root, "toolchain/src/lib.rs", CLEAN_RS)
            rc, _report, remaining, _stale = self.run_audit(root)
            self.assertEqual(rc, 1)
            self.assertTrue(any(f.rule == "R_DELAY" for f in remaining))

    def test_initial_fails(self):
        with tempfile.TemporaryDirectory() as root:
            write(
                root,
                "src/init_mod.v",
                CLEAN_V.replace("endmodule", "  initial q = 1'b0;\nendmodule\n"),
            )
            write(root, "toolchain/src/lib.rs", CLEAN_RS)
            rc, _report, remaining, _stale = self.run_audit(root)
            self.assertEqual(rc, 1)
            self.assertTrue(any(f.rule == "R_INITIAL" for f in remaining))

    def test_while_true_fails(self):
        with tempfile.TemporaryDirectory() as root:
            write(root, "src/clean_mod.v", CLEAN_V)
            write(
                root,
                "toolchain/src/lib.rs",
                CLEAN_RS + "\npub fn spin() {\n    while true {\n        break;\n    }\n}\n",
            )
            rc, _report, remaining, _stale = self.run_audit(root)
            self.assertEqual(rc, 1)
            self.assertTrue(any(f.rule == "R2_UNBOUNDED_LOOP" for f in remaining))

    def test_unbounded_for_fails(self):
        with tempfile.TemporaryDirectory() as root:
            write(root, "src/clean_mod.v", CLEAN_V)
            write(
                root,
                "toolchain/src/lib.rs",
                "pub fn forever_for() {\n    for _x in std::iter::repeat(1) {\n        break;\n    }\n}\n"
                "pub fn other(x: u8) -> u8 { if x > 0 { x } else { 0 } }\n",
            )
            rc, _report, remaining, _stale = self.run_audit(root)
            self.assertEqual(rc, 1)
            self.assertTrue(any(f.rule == "R2_UNBOUNDED_LOOP" for f in remaining))

    def test_direct_recursion_fails(self):
        with tempfile.TemporaryDirectory() as root:
            write(root, "src/clean_mod.v", CLEAN_V)
            write(
                root,
                "toolchain/src/lib.rs",
                "pub fn recurse(n: u8) -> u8 {\n    if n == 0 { 0 } else { recurse(n - 1) }\n}\n"
                "pub fn other(x: u8) -> u8 { if x > 1 { x } else { 1 } }\n",
            )
            rc, _report, remaining, _stale = self.run_audit(root)
            self.assertEqual(rc, 1)
            self.assertTrue(any(f.rule == "R1_RECURSION" for f in remaining))

    def test_long_always_fails(self):
        body = "\n".join(f"    q <= {i};" for i in range(70))
        text = (
            "`default_nettype none\nmodule long_mod(input clk, output reg [7:0] q);\n"
            "  always @(posedge clk) begin\n"
            f"{body}\n"
            "  end\n"
            "`ifdef FORMAL\n  always @(posedge clk) begin\n"
            "    assert (q == q);\n    assert (1);\n  end\n`endif\nendmodule\n"
        )
        with tempfile.TemporaryDirectory() as root:
            write(root, "src/long_mod.v", text)
            write(root, "toolchain/src/lib.rs", CLEAN_RS)
            rc, _report, remaining, _stale = self.run_audit(root)
            self.assertEqual(rc, 1)
            self.assertTrue(any(f.rule == "R4_LENGTH" for f in remaining))

    def test_long_rust_function_fails(self):
        lines = ["pub fn long_fn(x: u8) -> u8 {", "    let mut y = x;"]
        for i in range(70):
            lines.append(f"    y = y.wrapping_add({i % 3});")
        lines.append("    if y > 0 { y } else { 0 }")
        lines.append("}")
        with tempfile.TemporaryDirectory() as root:
            write(root, "src/clean_mod.v", CLEAN_V)
            write(root, "toolchain/src/lib.rs", "\n".join(lines) + "\n")
            rc, _report, remaining, _stale = self.run_audit(root)
            self.assertEqual(rc, 1)
            self.assertTrue(any(f.rule == "R4_LENGTH" for f in remaining))

    def test_stale_waiver_fails(self):
        with tempfile.TemporaryDirectory() as root:
            write(root, "src/clean_mod.v", CLEAN_V)
            write(root, "toolchain/src/lib.rs", CLEAN_RS)
            waivers = [
                {
                    "file": "src/missing.v",
                    "rule": "R4_LENGTH",
                    "symbol": "always@1",
                    "reason": "does not exist",
                    "issue": "test",
                }
            ]
            rc, _report, remaining, stale = self.run_audit(root, waivers)
            self.assertEqual(rc, 1)
            self.assertTrue(stale)
            self.assertEqual(remaining, [])

    def test_stale_waiver_rule_no_longer_fires(self):
        with tempfile.TemporaryDirectory() as root:
            write(root, "src/clean_mod.v", CLEAN_V)
            write(root, "toolchain/src/lib.rs", CLEAN_RS)
            waivers = [
                {
                    "file": "src/clean_mod.v",
                    "rule": "R_DELAY",
                    "symbol": "#delay",
                    "reason": "no delay is present",
                    "issue": "test",
                }
            ]
            rc, _report, _remaining, stale = self.run_audit(root, waivers)
            self.assertEqual(rc, 1)
            self.assertTrue(any("no longer fires" in row for row in stale))

    def test_hardcaml_absent_is_noted(self):
        with tempfile.TemporaryDirectory() as root:
            write(root, "src/clean_mod.v", CLEAN_V)
            write(root, "toolchain/src/lib.rs", CLEAN_RS)
            rc, report, remaining, stale = self.run_audit(root)
            self.assertEqual(rc, 0)
            self.assertEqual(remaining, [])
            self.assertEqual(stale, [])
            self.assertTrue(any("hardcaml/" in note for note in report.notes))

    def test_repo_audit_passes_with_checked_in_waivers(self):
        root = audit_mod.repo_root_from_script()
        rc, _report, remaining, stale = audit_mod.audit(root, audit_mod.WAIVERS)
        self.assertEqual(remaining, [], msg=remaining)
        self.assertEqual(stale, [], msg=stale)
        self.assertEqual(rc, 0)


if __name__ == "__main__":
    unittest.main()
