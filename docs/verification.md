# Verification

![Silicon metrics for commit 63b42d5](images/silicon-metrics-area-timing.png)

## Tiny Tapeout CI on `63b42d5`

Workflow run [51652944603](https://github.com/MatthewK84/protocol-emulator-asic/actions/runs/51652944603)
hardened merge commit `63b42d583b15c136b9c80eaa00a0e850a6d83886` after PR #21.
The STA constraint was `CLOCK_PERIOD` 30 ns. Claimed clock remains 33.333333 MHz.

| Job | Duration | Result |
| --- | --- | --- |
| `gds` | 20m48s | Flow complete |
| `precheck` | 6m59s | Precheck passed |
| `gl_test` | 27m47s | `TESTS=16 PASS=16 FAIL=0 SKIP=0` |
| `viewer` | 17s | GitHub Pages deploy succeeded |

- Detailed routing finished with 0 violations.
- Setup and hold checkers reported no violations on all three corners.
- LibreLane Possible Clock Frequencies, tool estimates only: slow 75.7136 MHz,
  typ 121.0560 MHz, fast 185.7374 MHz.
- Post-fill area: fill 950,498.84 um^2, active non-fill 248,455.42 um^2 (20.7%).
- IR-drop after `Project.SramPsmView`: VPWR worst 8.84e-05 V, VGND worst 7.35e-05 V,
  total power 3.43e-03 W, corner `nom_typ_1p20V_25C`.
- MaxSlew: 10 violators on `nom_slow_1p08V_125C`. MaxCap: 3 violators on all corners.
- Gate-level cut-through measurements matched the RTL min == max cycle counts
  44 / 59 / 46 / 2 / 6 / 48.

Documentation site: https://matthewk84.github.io/protocol-emulator-asic/
3D viewer: https://matthewk84.github.io/protocol-emulator-asic/viewer/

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
| Formal properties | `python3 formal/run_formal.py` | 9 of 9 PASS, unbounded k-induction; 12 of 12 mutants caught |

## Tiny Tapeout CI on `075cc91` baseline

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

On the `63b42d5` run:

- `Checker.MaxSlewViolations`: Max Slew violations on `nom_slow_1p08V_125C`
  (10 violators).
- `Checker.MaxCapViolations`: Max Cap violations on all three corners
  (3 violators).
- `'VSRC_LOC_FILES' was not given a value`.
- `44 Magic Illegal Overlap errors found.`
- `PNR_SDC_FILE` and `SIGNOFF_SDC_FILE` were unset.
- Early `GeneratePDN` PSM-0038 / PSM-0039 / PSM-0069 warnings and 13971
  power-grid violations. The later IR-drop report after the SRAM PSM view
  said VPWR and VGND were fully connected.
- KLayout and Magic DRC counts were not reported because those steps were
  skipped. Precheck supplied the KLayout DRC result.

On the `075cc91` baseline:

- `Checker.MaxSlewViolations`: 24 violators on `nom_slow_1p08V_125C`.
- `Checker.MaxCapViolations`: 4 violators overall.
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

`python3 formal/run_formal.py`, local run with Yosys 0.33, SymbiYosys 0.72, z3:

| Job | Mode | Induction depth | Result |
| --- | --- | --- | --- |
| `crc` | prove (unbounded) | 2 | PASS |
| `edge_sync` | prove (unbounded) | 2 | PASS |
| `fifo` | prove (unbounded) | 2 | PASS |
| `host_loader` | prove (unbounded) | 3 | PASS |
| `lane` | prove (unbounded) | 3 | PASS |
| `latmon` | prove (unbounded) | 3 | PASS |
| `leaf` | prove (unbounded) | 3 | PASS |
| `top` | prove (unbounded) | 4 | PASS |
| `watchdog` | prove (unbounded) | 2 | PASS |

The same script breaks 12 lines of RTL one at a time; every matching proof then
fails. `formal/README.md` lists each property and the limits of the proofs.

## Differential co-simulation

`scripts/diff_cosim.py` runs a cycle-by-cycle three-way check:

1. Hand-written Power-of-Ten RTL in `src/`
2. Hardcaml-emitted Verilog from `hardcaml/`
3. Rust reference simulator `toolchain/src/sim.rs` via `pe-toolchain cosim`

The Icarus testbench `test/diff_cosim/tb_diff.v` instantiates both chips, drives
identical `clk`, `rst_n`, `ui_in`, `uio_in`, and host-loader SPI writes, and
compares every clock:

- pins `uo_out`, `uio_out`, `uio_oe`
- lane 0/1 PCs and register files
- TX/RX FIFO levels
- CRC accumulators
- watchdog counters
- trigger bus and lane trigger set/clear pulses

Every `programs/*.s` image is loaded through the host loader:
`uart_tx`, `uart_rx`, `spi_mode0`..`spi_mode3`, `i2c_write`, `i2c_400k_note`,
`crc_frame`, `cross_trigger`, `cutthru_fwd`, `cutthru_loop`, `cutthru_rx`,
`crc_stream`, `usb_ls`, `jtag_idcode`, `eth_10baset`, `eth_10baset_rx`, `cutthru_tx`, `cutthru_xt`, `wire_frame`, and `wire_frame_tx`.

```sh
eval $(opam env)
python3 scripts/diff_cosim.py
python3 scripts/diff_cosim.py --inject-fault
```

`--inject-fault` flips bit 0 of the Hardcaml `uo_out` at cycle 40. The checker
must exit non-zero and print cycle, signal, expected/actual hex, instruction,
program, and seed.

Captured fault-injection trace:

```
MISMATCH cycle=41 signal=uo_out expected=0xe actual=0xf instr=0x0000 program=crc_frame seed=1
```

A local run of all 18 programs compared 515948 cycles with 100% pin and
architectural agreement between `src/`, Hardcaml, and the Rust model.

The Rust model is checked on every program and every clock. The testbench writes
the core inputs and the full state (`test/diff_cosim/core_trace.vh`), and
`pe-toolchain cosim` replays those inputs and requires an exact match of pins,
trigger lines, cycle counter, PCs, registers, flags, FIFO levels, CRC, watchdog,
and timestamps. There is no alignment search and no cycle of slack.

Only non-zero words go through the host loader; the testbench zero-fills the rest
of the memory directly.

## Fuzzing

`scripts/fuzz.py` runs random programs, pin activity, host frames, pauses, single
steps, and resets through `src/`, Hardcaml, and the Rust model at once. All three
must agree on every clock.

```sh
python3 scripts/fuzz.py --seed 1 --cases 400            # what CI runs on each push
python3 scripts/fuzz.py --seed 1 --first 17 --cases 1   # replay one case exactly
```

- A case depends only on the seed and its index.
- Host traffic includes unknown opcodes, bad lanes, frames that are too short or
  too long, and chip select dropped in the middle of a byte.
- Resets go through `rst_n`, `ena`, or both, in the middle of execution.
- Some clocks carry a pin glitch between edges, which nothing may notice.
- Coverage must be complete: 93 bins over every opcode and sub-operation, every
  host opcode, and 20 events such as branch directions, full FIFOs, watchdog and
  event exits, zero and non-zero CRC residues, cross-lane triggers, and stuffing
  errors. A missing bin fails the run.
- A failure is shrunk and written to `test/regressions/`. Every saved case is
  replayed first on each run.

Local run: seed 20261227, 600 cases, 780594 clocks, no mismatch, 93 of 93 bins.
CI runs seed 1 on each push and a new date-based seed every night.

The fuzzer found two disagreements when it was first run, both in the reference
models and not in `src/`. The Rust model read the majority vote one clock early.
Hardcaml returned FIFO data for `RX_POP` with an illegal lane and did not raise
the sticky fault for bad operands. Bounded equivalence had missed that one.

## Hardcaml formal equivalence

`formal/equiv/run_equiv.py` re-emits Hardcaml Verilog and checks it against
`src/` with Yosys. Local run, Yosys 0.33:

| Module | Method | Status | Notes |
| --- | --- | --- | --- |
| `pe_alu` | `equiv_simple` | PROVED combinational | |
| `pe_decode` | `equiv_simple` | PROVED combinational | |
| `pe_crc` | `equiv_induct` | PROVED k-induction | |
| `pe_trig` | `equiv_induct` | PROVED k-induction | |
| `pe_watchdog` | `equiv_induct` | PROVED k-induction | Debug `count` port stripped on the Hardcaml side |
| `pe_fifo` | `equiv_induct` | PROVED k-induction | |
| `pe_edge_sync` | `equiv_induct` | PROVED k-induction | |
| `pe_regfile` | `equiv_induct` | PROVED k-induction | |
| `pe_lane` | `miter` + `sat -seq 6` | BOUNDED depth 6 | Induction did not close; BMC found no counterexample |
| `host_loader` | `miter` + `sat -seq 16` | BOUNDED depth 16 | Induction did not close; BMC found no counterexample |
| `pe_core` | `miter` + `sat -seq 4` | BOUNDED depth 4 | `src` IMEM uses `formal/equiv/sram_stub.v`; Hardcaml uses its behavioral RAM |

```sh
eval $(opam env)
python3 formal/equiv/run_equiv.py
```

The same command runs the negative mutation test. It copies `src/pe_alu.v` to a
temporary directory, changes the AND case into OR, and requires Yosys to fail
the equivalence check. Captured result:

```
mutated src/pe_alu.v AND->OR in /tmp/pe_alu_mut_.../pe_alu.v; suite status=FAIL; yosys_caught=True
MUTATION CAUGHT
```

## What was not run

- Vivado synthesis or implementation on the Zybo Z7-20, or any run on the board.
  `fpga/zybo-z7-20/` holds the build, and CI only simulates its wrapper
- Physical RP2350 demo-board hardware bench test
- Yosys EQY equivalence check (`Yosys.EQY` was gated off in the LibreLane run)

No FPGA benchmark numbers are reported.

## AI tool use

Jane Street asks entrants to describe AI assistance. This repository was
implemented with the Cursor/Grok coding agent. The agent wrote RTL, the Rust
toolchain, tests, and documentation, then ran the local checks listed above.
The `075cc91` and `63b42d5` GDS, precheck, gate-level, and viewer numbers in
this file were read from those commits' GitHub Actions logs and the matching
run artifacts. The documentation graphics and Pages site were also produced
with the same agent.
Human review is still required before a shuttle submission, especially for
the remaining MaxSlew / MaxCap warnings and silicon bring-up.
