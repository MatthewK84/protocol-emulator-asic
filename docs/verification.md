# Verification

## What was run

Local environment for this PR:

- Icarus Verilog 12.0
- Verilator 5.020
- Yosys 0.33, SymbiYosys 0.72, z3
- cocotb 2.1.0
- Rust 1.83.0

Commands and outcomes:

| Check | Command | Result |
| --- | --- | --- |
| Icarus compile | `iverilog -g2005 -Wall -I src ...` | Clean compile |
| Verilator lint | `verilator --lint-only -Wall -Wno-DECLFILENAME ...` | Clean after the Tiny Tapeout filename waiver |
| cocotb RTL | `cd test && make` | `TESTS=11 PASS=11 FAIL=0 SKIP=0` after the SRAM fetch change |
| Rust fmt | `cargo fmt --check` | Pass |
| Rust clippy | `cargo clippy --all-targets -- -D warnings` | Pass |
| Rust test | `cargo test` | 4 tests passed |
| Formal FIFO | `sby -f formal/fifo.sby` | PASS, BMC depth 20 |
| Formal watchdog | `sby -f formal/watchdog.sby` | PASS, BMC depth 20 |

## cocotb coverage

The suite is pin-level and GLS-safe under `-DGL_TEST`:

- reset hygiene and identity read
- host IMEM write/read
- reload after `ena=0` power-down model
- invalid host opcode sets the fault sticky bit
- UART TX and RX
- SPI controller modes 0-3
- I2C open-drain ACK path
- programmable CRC framing
- cross-lane trigger
- WAIT watchdog timeout

## Formal properties

- FIFO count stays within 0..4; empty and full match the count; reset clears it.
- Watchdog count stays within 0..65536; reset clears it.

These are bounded proofs of the leaf modules, not a full-chip proof.

## What was not run

- A passing Tiny Tapeout GDS / LibreLane run of the SRAM version has not been
  reported yet. Commit `209f9a1` routed with 0 detailed-routing DRC errors.
  `OpenROAD.IRDropReport` then failed with PSM-0069 because the power-grid
  check treated the SRAM LEF Metal4 obstruction band as metal. The same run
  reported slow-corner setup slack of -0.862 ns at a 20 ns period.
- Tiny Tapeout precheck
- Gate-level simulation
- Vivado synthesis or implementation on the Zybo Z7-20

No LVS, GLS, or FPGA benchmark numbers are reported. Area and slack above are
from the failed `209f9a1` harden only.

## AI tool use

Jane Street asks entrants to describe AI assistance. This repository was
implemented with the Cursor/Grok coding agent. The agent wrote RTL, the Rust
toolchain, tests, and documentation, then ran the local checks listed above.
Human review is still required before a shuttle submission, especially for
timing closure, SRAM substitution if the FF memory does not fit, and silicon
bring-up.
