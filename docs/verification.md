# Verification

## What was run

Local environment used for the RTL, formal, and Rust checks:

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

## Tiny Tapeout CI on `075cc91`

Workflow run [51626418068](https://github.com/MatthewK84/protocol-emulator-asic/actions/runs/51626418068)
hardened commit `075cc919eb1587b0f8431121b0465ba2c1665390` with LibreLane 3.1.0
and PDK `ihp-sg13cmos5l` version `e73adb4045731ddec21634146d536380057f6a26`.
The STA constraint in that run was `create_clock -period 30.0000`.

| Job | Duration | Result |
| --- | --- | --- |
| `gds` | 37m02s | Flow complete |
| `precheck` | 8m37s | Precheck passed |
| `gl_test` | 11m55s | `TESTS=11 PASS=11 FAIL=0 SKIP=0` |
| `viewer` | 21s | GitHub Pages deploy succeeded |

Live viewer: https://matthewk84.github.io/protocol-emulator-asic/

### GDS, timing, IR drop, and LVS

- Detailed routing finished with `[INFO DRT-0199] Number of violations = 0`.
  `Check for Routing DRC errors clear.`
- Setup checker: `No setup violations found`. Hold checker:
  `No hold violations found`.
- Slow-corner setup worst slack `+2.131613 ns` on `nom_slow_1p08V_125C`.
  The worst path is the SRAM fetch into a falling-edge flop: arrival
  `13.526501 ns`, required `15.658113 ns`, `slack (MET)`.
- Fast-corner hold worst slack `+0.114218 ns` on `nom_fast_1p32V_m40C`.
- Typical-corner setup worst slack `+5.998073 ns`; hold worst slack
  `+0.305919 ns`.
- LibreLane possible-frequency table: slow `72.6329 MHz`, typ `116.2226 MHz`,
  fast `177.9922 MHz`. Those figures are tool estimates at the 30 ns
  constraint. The claimed hardened clock remains 33.333333 MHz.
- `OpenROAD.IRDropReport` after `Project.SramPsmView`: all shapes on `VPWR`
  and `VGND` connected. `VPWR` average IR drop `6.73e-06 V`, worst
  `1.03e-04 V`. `VGND` average IR drop `6.16e-06 V`, worst `8.98e-05 V`.
  Corner `nom_typ_1p20V_25C`, total power `3.42e-03 W`.
- Netgen LVS: `Circuits match uniquely.` `Check for LVS errors clear.`
- Antenna report: `Passed`. Manufacturability DRC in LibreLane is `N/A`
  because `RUN_KLAYOUT_DRC` and `RUN_MAGIC_DRC` are 0. Full KLayout DRC ran
  in precheck.
- Post-fill cell report: 2 macros (`56254.21 um^2`), 82683 fill cells
  (`951269.96 um^2`), 1094 sequential cells (`53593.75 um^2`), 8826
  multi-input combinational cells (`85527.19 um^2`), 2138 timing-repair
  buffers (`28994.11 um^2`), total 96918 instances and `1198954.26 um^2`.

### Precheck

IHP-SG13CMOS5L KLayout DRC settings from the precheck log:

- tables selected: `main`
- KLayout threads: 2, tiled mode
- FEOL, BEOL, OFFGRID, ANGLE, PIN, FORBIDDEN, RECOMMENDED: enabled
- `Minimum DRC enabled: false`
- `CONNECTIVITY_RULES enabled: true`
- DRC runtime: `282.58 seconds`

Then:

- `0 zero-area shapes`, `0` total zero-area objects
- top macro name, forbidden layer, prBoundary, pin, and Verilog syntax
  checks ran and the job printed
  `Precheck passed for .../tt_um_matthewk84_dual_pin_cpu.gds`

### Gate-level simulation

cocotb 2.1.0 on Icarus Verilog 13.0, `-DGL_TEST` netlist from this harden:

`TESTS=11 PASS=11 FAIL=0 SKIP=0`, `33723440.01 ns` simulated time in
`664.78 s`.

## Warnings that did not fail the flow

These are warnings. LibreLane still printed `Flow complete.`

- `Checker.MaxSlewViolations`: Max Slew violations on `nom_slow_1p08V_125C`
  (24 violators in the post-PnR STA summary).
- `Checker.MaxCapViolations`: Max Cap violations on `nom_fast_1p32V_m40C`,
  `nom_slow_1p08V_125C`, and `nom_typ_1p20V_25C` (4 violators overall).
- The same STA summary also lists 4 max-fanout violators. Fanout did not
  appear as a separate flow-warning banner.
- `'VSRC_LOC_FILES' was not given a value`, which may make IR-drop analysis
  inaccurate. The log says this warning may be ignored when the design is
  not a top-level chip integration.
- `44 Magic Illegal Overlap errors found.` `ERROR_ON_ILLEGAL_OVERLAPS` is 0.
- `PNR_SDC_FILE` and `SIGNOFF_SDC_FILE` were unset, so LibreLane used the
  generic fallback SDC.
- `OpenROAD.GeneratePDN` reported PSM-0038 / PSM-0039 / PSM-0069 warnings
  and `Checker.PowerGridViolations` counted 13971 power-grid violations.
  The later IR-drop report, after the SRAM PSM view, said VPWR and VGND
  were fully connected. The checker text says those PSM counts may be
  ignored if LVS passes.
- LibreLane KLayout DRC and Magic DRC counts were not reported because those
  steps were skipped. Precheck supplied the KLayout DRC result.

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

- Vivado synthesis or implementation on the Zybo Z7-20
- Physical RP2350 demo-board hardware bench test
- Hardcaml equivalence model
- Yosys EQY equivalence check (`Yosys.EQY` was gated off in the LibreLane run)

No FPGA benchmark numbers are reported.

## AI tool use

Jane Street asks entrants to describe AI assistance. This repository was
implemented with the Cursor/Grok coding agent. The agent wrote RTL, the Rust
toolchain, tests, and documentation, then ran the local checks listed above.
The `075cc91` GDS, precheck, gate-level, and viewer numbers in this file were
read from that commit's GitHub Actions logs and the matching run artifacts.
Human review is still required before a shuttle submission, especially for
the remaining MaxSlew / MaxCap warnings and silicon bring-up.
