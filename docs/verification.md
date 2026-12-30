# Verification

![Silicon metrics of the hardened design](images/silicon-metrics-area-timing.png)

## Tiny Tapeout CI on the hardened commit

Workflow run [52185684388](https://github.com/MatthewK84/protocol-emulator-asic/actions/runs/52185684388)
hardened commit `3576387` with `CLOCK_PERIOD` 16.66 ns, LibreLane 3.1.0, and the
`ihp-sg13cmos5l` PDK. [harden.json](harden.json) holds the numbers;
`scripts/harden_summary.py` wrote it from the run's `GDS_logs` artifact.

| Job | Duration | Result |
| --- | --- | --- |
| `gds` | 30m43s | Flow complete |
| `precheck` | 7m17s | Precheck passed |
| `gl_test` | 22m18s | `TESTS=38 PASS=38 FAIL=0 SKIP=0` |
| `viewer` | 0m24s | GitHub Pages deploy succeeded |

| Post-route check | Slow, 1.08 V 125 C | Typical, 1.20 V 25 C | Fast, 1.32 V -40 C |
| --- | ---: | ---: | ---: |
| Worst setup slack | +2.718 ns | +7.993 ns | +9.372 ns |
| Worst hold slack | +0.579 ns | +0.284 ns | +0.104 ns |
| Setup violations | 0 | 0 | 0 |
| Hold violations | 0 | 0 | 0 |
| Max slew violations | 26 | 10 | 1 |
| Max capacitance violations | 1 | 1 | 1 |

- Detailed routing: 0 errors. LVS: circuits match. Antenna: 0 violations.
- Area without fill: 440,805 um^2, 37.9 % of the placed and filled area.
- IR drop, typical corner: worst 1.23e-04 V on VPWR and 1.24e-04 V on VGND, 6.33e-03 W total.
- Tool frequency estimates, not claims: 71.73 / 115.38 / 176.79 MHz (slow / typical / fast).

[architecture.md](architecture.md#clock) has the clock sweep, the slew and capacitance
sweep, and what each remaining violation is.

## Checks and commands

CI runs all of these on every push, except where noted.

| Check | Command | Result |
| --- | --- | --- |
| cocotb on RTL | `cd test && make` | 103 of 103 pass |
| cocotb on the netlist | `gds` workflow, `gl_test` job ([job 162817173343](https://github.com/MatthewK84/protocol-emulator-asic/actions/runs/52606173799/job/162817173343)) | `TESTS=77 PASS=73 FAIL=0 SKIP=4`. The four are too long for this run: three with random orders and one that only records |
| Latency benchmark | `make -C test -j4 bench` | 1078 frames, 0 jitter in every deterministic workload |
| Formal properties | `python3 formal/run_formal.py` | 10 of 10 proved, unbounded; 18 of 18 mutants caught |
| Protocol library | `cd test && make COCOTB_TEST_MODULES=test_library,test_rfid` | Every program talks to a device model. The two RFID programs run on RTL only |
| sigrok | `python3 scripts/sigrok_check.py` | 19 of 19 read back; 19 of 19 planted mistakes refused |
| Frame guard | `cd test && make COCOTB_TEST_MODULES=test_frame_guard` | All limits, 240 random orders, 8 clocks for every edge |
| Website | `python3 scripts/check_pages_layout.py` | Every control used at five screen sizes |
| Differential co-simulation | `python3 scripts/diff_cosim.py` | 39 programs, 2653288 cycles, no mismatch |
| Fuzzing | `python3 scripts/fuzz.py --seed 1 --cases 400` | No mismatch, 106 of 106 coverage bins; new seed every night |
| Hardcaml equivalence | `python3 formal/equiv/run_equiv.py` | 12 of 12 modules proved; 5 of 5 mutants caught |
| Rust | `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test` | 51 tests pass, no warnings |
| Lint | `iverilog -g2005 -Wall`, `verilator --lint-only -Wall` | Clean |
| Power of Ten audit | `python3 scripts/power_of_ten_audit.py` | No unwaived violation |
| Zybo wrapper | `fpga_wrapper` job in `test.yaml` | All six cases behave as they must |
| Zybo board | `python3 fpga/zybo-z7-20/sim/compare_capture.py`, `python3 fpga/zybo-z7-20/decode_capture.py fpga/zybo-z7-20/results` | [Passed on December 30, 2026](../fpga/zybo-z7-20/results/README.md): 65,535 passes in a row, and the recorded outputs match the simulation |
| Demo-board loader | `micropython host/selftest.py` | Passes against a stub of the SDK |

## Harden warnings

LibreLane finished with these warnings:

- Max slew 26 / 10 / 1 (slow / typical / fast) and max capacitance 1 in each corner, all on
  SRAM macro pins, plus 7 max-fanout violations.
- 159 Magic illegal overlaps, from the SRAM LEF obstruction band.
- `VSRC_LOC_FILES`, `PNR_SDC_FILE`, and `SIGNOFF_SDC_FILE` are unset, so LibreLane uses its
  own supply locations and constraints file.
- `GeneratePDN` reports 12024 power-grid violations early on. The later
  IR-drop step reports both nets fully connected, and LVS matches.
- KLayout and Magic DRC are off inside LibreLane. Precheck runs the full KLayout DRC.

## Earlier hardens

| Commit | Period | Result | Gate-level |
| --- | --- | --- | --- |
| `209f9a1` | 20 ns | Setup failed by 0.862 ns | not run |
| `8b83fc0` | 25 ns | Setup failed by 0.368 ns | not run |
| `075cc91` | 30 ns | Setup +2.132 ns, hold +0.114 ns | 11 of 11 |
| `63b42d5` | 30 ns | 0 setup and hold violations | 16 of 16 |
| `9edcf0b` | 16.66 ns | Setup +2.192 ns, hold +0.128 ns; no packet buffers | 33 of 33 |

## cocotb coverage

These tests drive and check pins only, so the same code runs on the netlist:

- reset hygiene and identity read
- host IMEM write/read
- reload after `ena=0` power-down model
- invalid host opcode sets the fault sticky bit
- UART TX and RX
- SPI controller modes 0-3
- I2C open-drain ACK path
- programmable CRC framing
- cross-lane trigger
- WAIT watchdog timeout, twice in a row
- cut-through latency with zero jitter, and the wire-format loopback
- back-to-back `PULL` and `PUSH`, `HOST_STEP`, CRC read after step, and NRZI and
  Manchester decoding (`test_regressions.py`, one test per silicon bug that was fixed)
- CRC-5, 15, 16, and 32 golden vectors on pins (`test_crc.py`)
- low-speed USB, JTAG IDCODE, Ethernet loopback, and 10 Mbps Ethernet receive
  (`test_protocols.py`)
- packet buffers, bursts, the start level, one program per lane, and bad arguments
  (`test_buffers.py`)

Two more files run on the RTL only, because they are too long for the netlist.
`test_loader.py` runs `host/pe_loader.py` through a stub of the demo-board SDK.
`test_buffers_long.py` fills both buffers and sends Ethernet frames of 1, 253, and 1,514
bytes from one lane to the other at 10 Mbps, with the host at its SPI limit.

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
| `pktbuf` | prove (unbounded) | 3 | PASS |
| `top` | prove (unbounded) | 4 | PASS |
| `watchdog` | prove (unbounded) | 2 | PASS |

The same script breaks 18 lines of RTL one at a time; every matching proof then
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
- TX/RX FIFO levels and packet buffer state
- CRC accumulators
- watchdog counters
- trigger bus and lane trigger set/clear pulses

Every `programs/*.s` image is loaded through the host loader:
`uart_tx`, `uart_rx`, `spi_mode0`..`spi_mode3`, `i2c_write`, `i2c_400k_note`,
`crc_frame`, `cross_trigger`, `cutthru_fwd`, `cutthru_loop`, `cutthru_rx`,
`crc_stream`, `usb_ls`, `jtag_idcode`, `eth_10baset`, `eth_10baset_rx`,
`eth_tx_10m`, `eth_rx_10m`, `cutthru_tx`, `cutthru_xt`, `wire_frame`, `wire_frame_tx`,
and the rest of the folder, 34 in all.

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

A local run of all 39 programs compared 2653288 cycles with 100% pin and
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
- Coverage must be complete: 106 bins over every opcode and sub-operation, every
  host opcode, and 27 events such as branch directions, full FIFOs and buffers, watchdog and
  event exits, zero and non-zero CRC residues, cross-lane triggers, and stuffing
  errors. A missing bin fails the run.
- A failure is shrunk and written to `test/regressions/`. Every saved case is
  replayed first on each run.

Local run: seed 1, 400 cases, 543300 clocks, no mismatch, 106 of 106 bins.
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
| `pe_pktbuf` | `scorr` + `pdr` | PROVED unbounded | Macros cut out; see below |
| `pe_lane` | `scorr` + `pdr` | PROVED unbounded | Debug outputs stripped on the Hardcaml side |
| `host_loader` | `scorr` + `pdr` | PROVED unbounded | |
| `pe_core` | `scorr` + `pdr` | PROVED unbounded | All eight macros cut out; see below |

The last three were once checked for 6, 16, and 4 clocks only. They now hold for runs of
any length: ABC pairs up the registers itself, because Hardcaml emits most of them without
a name. [formal/equiv/README.md](../formal/equiv/README.md) explains the method and what
it assumes about the memories. A module that is not fully proved fails the run.

```sh
eval $(opam env)
python3 formal/equiv/run_equiv.py
```

The same command puts five bugs into copies of `src/`, one at a time: in the ALU, a lane, the
packet buffer, and two in the program memories. Each must give a counterexample, and all
five do. A solver error or a timeout does not count as caught.

## Ethernet at 10 Mbps

`eth_tx_10m.s` sends whole frames at 6 clocks per bit, with the preamble and a CRC-32 worked
out on the way. `eth_rx_10m.s` stores every byte that arrives. Both use the
[packet buffers](architecture.md#packet-buffers).

- `toolchain/tests/eth_tx_10m.rs` checks every clock of frames from 1 to 1,514 bytes against
  a separate model of the standard. `eth_rx_10m.rs` does the same for the receiver.
- `test/test_buffers_long.py` runs both programs at once on the RTL. A 1,514-byte frame
  crosses with no wrong bits and reads back byte for byte.
- `scripts/diff_cosim.py` runs both on all three models, with a frame too long for the RX buffer.

## What was not run

- The host port from an outside SPI host on the Zybo board. The board run used the built-in
  self-test, so chip and test share one clock
- Physical RP2350 demo-board hardware bench test
- Any protocol program against a real device, except I2C with the Zybo's audio codec. Each was
  tested against a model written from the standard, by the same agent as the program
- The Pmod: it is a parts list and net tables, not a built board
- Yosys EQY inside LibreLane (`Yosys.EQY` was gated off). The Hardcaml equivalence
  above is a separate check

The Zybo numbers are in [its results page](../fpga/zybo-z7-20/results/README.md). They say nothing
about the timing of the ASIC.

## AI tool use

Jane Street asks entrants to describe AI assistance. AI coding agents wrote most of this
repository, in two stages.

1. **Cursor/Grok agent** (merged pull requests up to #27): the first RTL, the Rust
   toolchain, the cut-through and wire-format work, the Hardcaml model, differential
   co-simulation, equivalence checks, the audit script, and the documentation site.
2. **Claude Code** (commits after pull request #27): the 60 MHz fetch path, the unbounded
   proofs and mutation checks, the fuzzer, streaming CRC, the benchmark, the USB, JTAG, and
   Ethernet programs, the packet buffers, the protocol library, the frame guard, the Zybo
   build, the RP2350 loader, the Pmod design, the harden sweeps, the website, and the
   documents.

The second stage found and fixed bugs in the first: the `SYNC` bit helpers did not decode
per bit, back-to-back FIFO instructions were wrong, a second watchdog timeout fired at
once, `HOST_STEP` never executed, and a CRC read right after a step was stale.

The agents also supplied ideas, not only code. The packet buffers, the frame guard, the
protocol library, the public random draw, sigrok as an outside judge, and the planted
mistakes were agent proposals that the author approved.

The author reviewed every line of code, set the goals, and made these decisions:

- The two-lane design, to align with Jane Street's trading requirements.
- Which protocols to support first. They had to fit the contest parameters and run on a board the
  author owns, the Zybo Z7-20, so that the entry is more than a toy.
- Holding the code to the Power of Ten rules, adapted for this repository in
  [power-of-ten.md](power-of-ten.md).
- What gets merged. The author approved the plan for the second stage and merged both stages.

The agents ran the checks listed here, and the silicon numbers are read from GitHub
Actions artifacts, not typed from memory.

What an agent cannot vouch for, and a person should check before submission: the SRAM pin
violations listed above, the parts and pin numbers in `hardware/pmod/README.md` marked as
unconfirmed, and anything on real hardware. The author ran the board checks and filmed them; the
agent read the results from that video and from the recordings.
