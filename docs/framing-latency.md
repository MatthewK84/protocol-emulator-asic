# Cut-through framing latency

![Cut-through framing latency timeline](images/framing-latency-timeline.png)

This note is the cycle budget for Dual-Engine Pin CPU v2 pin-to-lane-to-pin
paths. Architectural stage counts come from the RTL. Cycle totals under
**Measured RTL cocotb** were taken from `test/test.py` at the hardened
`30 ns` clock (`info.yaml` `clock_hz` 33333333). Those totals are simulation
measurements, not estimates.

## Pin-to-lane-to-pin pipeline

| Stage | Module | Cycles | RTL anchor |
| --- | --- | --- | --- |
| Board pin capture | `pe_sync2` | 2 | `src/pe_sync2.v`: `stage0` then `stage1`, `sync_out = stage1` |
| Top-level `ui_in` / `uio_in` | `tt_um_matthewk84_dual_pin_cpu` | included above | `src/project.v` |
| Instruction fetch align | `pe_imem` | 0 extra once running | `src/pe_imem.v`: next PC drives the SRAM address pins, which capture on the rising edge |
| RUN to first execute | `pe_core` | 1 after `HOST_RUN` is already synchronized | `src/pe_core.v` `fetch_valid` |
| Decode | `pe_decode` | 0 (combinational) | `src/pe_decode.v` |
| Single-cycle execute | `pe_lane` | 1 | `src/pe_lane.v` `ST_EXEC` |
| Pin drive | `pe_lane` / `pe_core` | 0 after the execute edge | `src/pe_lane.v` `pin_out`; `src/pe_core.v` `uio_out` / `uio_oe` combinational from registered pins |
| Cross-lane SET | `pe_lane` then `pe_trig` | 1 to raise the held line | `src/pe_lane.v` TRIG SET; `src/pe_trig.v` `lines` |
| Cross-lane WAIT | `pe_lane` | 2 minimum if the line is already high | `src/pe_lane.v` `ST_TRIG` |
| EXT_TRIG | `pe_sync2` + `pe_trig` | 2 sync + 1 trig register | `src/project.v` `s_ui5`; `src/pe_trig.v` `lines` |

`SET` / `OUT` / `OE` update `pin_out` / `pin_oe` on the execute edge. `uio_out`
does not add another register stage.

A synchronized input is visible to `IN` / `WAIT` / `JMP PIN` only after the
two `pe_sync2` flops. In the UART RX cocotb run, `WAIT fall` retired three
cycles after the testbench drove the start bit, which matches two sync flops
plus the WAIT execute edge.

## Variable-latency branches and stalls

These paths are bounded, but min latency and max latency are not equal unless
software avoids them or uses cut-through mode.

| Hazard | Where | Why latency varies |
| --- | --- | --- |
| `WAIT` | `src/pe_lane.v` `ST_WAIT`, `wait_hit` | Retires on the pin event or on watchdog expiry |
| `DELAY` with X / `{Y,X}` | `src/pe_lane.v` `delay_value` | Count comes from a register |
| FIFO back-pressure | `src/pe_lane.v` `ST_FIFO`, `fifo_rdy` | Default `PULL`/`PUSH` enters `ST_FIFO` while TX is empty or RX is full |
| `TRIG WAIT` | `src/pe_lane.v` `ST_TRIG` | Duration depends on when the other lane or `EXT_TRIG` raises the line |
| `SYNC EDGE` | `src/pe_lane.v` `ST_SYNC` | Waits for `pe_edge_sync` |
| `JMP PIN` / `JMP NPIN` | `src/pe_lane.v` `jmp_take` | Still one cycle, but the next PC depends on a pin |
| Host SPI | `host_loader` | Bit time depends on `HOST_SCK`, and is off the pin datapath |

The watchdog loads on the clock that enters a stall. A stall that is never
satisfied retires after `N` full waiting cycles for a programmed limit of `N`,
every time. `test_watchdog_twice` measures 103 cycles between pin edges for
`N = 100`: one cycle to enter the stall, 100 waiting, one to retire, one `SET`.

## Cut-through mode

`CFG` index 2 (`PE_CFG_CUTTHRU` in `src/pe_isa.vh`) sets `cutthru`.

In that mode a `PUSH`/`PULL` that cannot complete retires in one cycle with
`tmo_flag` set and never enters `ST_FIFO`.
`formal/lane.sby` proves that an instruction issued in cut-through mode never
enters the FIFO stall.

Zero-jitter framing programs in `programs/cutthru_*.s` use `DELAY`, not
`WAIT`, keep the TX FIFO unused, and mark frames with trigger 0 / trigger 1.

`pe_latmon` (`src/pe_latmon.v`) counts rising edges from trigger 0 to
trigger 1, records min/max/last, and counts FIFO stall cycles. `jitter` is
`frames >= 2 && min != max`.

## Measured RTL cocotb

Clock in the new tests: 30 ns. Each row is min == max over the listed samples.

| Path | Program | Measured cycles | Samples |
| --- | --- | --- | --- |
| TX SOF pin to EOF pin | `cutthru_tx.s` | 44 | `[44, 44, 44, 44]` |
| TX SOF to next SOF | `cutthru_tx.s` | 59 | `[59, 59, 59]` |
| `pe_latmon` trigger 0 to trigger 1 | `cutthru_tx.s` | 47 | min=max=47, frames=4, stalls=0 |
| RX `TRIG_ANY` to EOF pin | `cutthru_rx.s` | 46 | `[46, 46, 46, 46]` |
| Cross-lane `TRIG_ANY` to lane 1 P0 | `cutthru_xt.s` | 2 | `[2, 2, 2, 2]` |
| Pin-forward `TRIG_ANY` to HALT | `cutthru_fwd.s` | 6 | `[6, 6, 6, 6]` |
| Loopback TX SOF to RX EOF | `cutthru_loop.s` | 48 | `[48, 48, 48, 48]` |
| Loopback TX SOF interval / RX EOF interval | `cutthru_loop.s` | 59 / 59 | `[59, 59, 59]` |

At 30 ns, 44 cycles is 1320 ns and 2 cycles is 60 ns. Those times are
conversions of the measured cycle counts, not separate timing measurements.

CI gate-level simulation of the merged `63b42d5` netlist, workflow run
`51652944603`, reported `TESTS=16 PASS=16 FAIL=0 SKIP=0`. The same pin-level
cut-through assertions passed under `GATES=yes`: TX SOF-to-EOF 44, TX
SOF-to-SOF 59, RX TRIG_ANY-to-EOF 46, cross-lane 2, pin-forward 6, and
loopback TX-SOF-to-RX-EOF 48, each with min == max. The `pe_latmon` 47-cycle
row remains an RTL measurement; the gate-level log did not print the
hierarchical latmon counters.

## Streaming CRC

`programs/crc_stream.s` appends and checks a CRC with no packet buffer. The CRC
engine takes one bit per clock and never stalls the lane, so the cost is only the
instructions that feed it.

| Side | Instructions per bit | Registers used | Program words |
| --- | --- | --- | --- |
| Lane 0, append | 2: `mov acc, osr`, `crcstep` | ACC, X, Y, OSR, ISR, CNT, WDL | 44 |
| Lane 1, check | 1: `crcsteppin p0` | ACC, Y, ISR, WDL | 33 |

- Every data edge, payload and CRC alike, falls on a 20-clock grid. The first CRC
  bit follows the last payload bit with no gap.
- The verdict pin moves 22 clocks after the frame line falls, for every code and
  for good and bad frames alike. That includes two synchronizer clocks.
- The receiver pushes `{bad, stamp low, stamp high}`; the stamp is the cycle
  counter at the check.

Configuration, checked against the published value for `123456789`:

| Code | `WR_CRC` poly | init | Lane 0 XOR | Lane 1 XOR | Control byte | Check value |
| --- | --- | --- | --- | --- | --- | --- |
| CRC-5/USB | `0x14` | `0x1F` | `0x1F` | `0x06` | `0x45` | `0x19` |
| CRC-15/CAN | `0x4599` | `0` | `0` | `0` | `0x8F` | `0x059E` |
| CRC-16/USB | `0xA001` | `0xFFFF` | `0xFFFF` | `0xB001` | `0x50` | `0xB4C8` |
| CRC-16/CCITT (IBM-3740) | `0x1021` | `0xFFFF` | `0` | `0` | `0x90` | `0x29B1` |
| CRC-32/Ethernet | `0xEDB88320` | `0xFFFFFFFF` | `0xFFFFFFFF` | `0xDEBB20E3` | `0x60` | `0xCBF43926` |

The control byte is `{refout, refin, width[5:0]}`. Reflected codes take the
bit-reversed polynomial. The program always sends bit 0 first, so for the two
codes that are not reflected the host bit-reverses each payload byte. The lane 1
XOR value is the remainder that any good frame leaves, so a good frame reads 0.

`toolchain/tests/crc.rs` sends the check string and flips every wire bit of a
two-byte frame in turn. `test/test_crc.py` checks the same codes on RTL pins, with
five flips each. Both reject every flip.

## Benchmark

```sh
make -C test -j4 bench    # output/bench.json, bench.csv, bench.md
```

`test/bench.py` times pin edges in RTL simulation, over 1078 frames. CI runs it on
every push and fails if any workload marked deterministic shows a single clock of
jitter. `BENCH_SEED` changes the start phase, payloads, host traffic, and flipped
bits. The CSV holds one row per frame with the start, SFD, CRC-done, and trigger
clocks.

<!-- bench:begin -->
Seed 20270118. Clock counts are simulation measurements. Nanoseconds convert the maximum at the hardened clock, 33.33 MHz.

| Workload | Kind | Measured path | Frames | Min | Median | p99 | Max | Jitter | Max ns | Frame period | Gap |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `tx` | nominal | SOF pin to EOF pin | 120 | 44 | 44 | 44 | 44 | 0 | 1320.0 | 59 | 15 |
| `tx_burst` | nominal, zero idle bits | Marker rise to marker fall | 128 | 61 | 61 | 61 | 61 | 0 | 1830.0 | 64 | 3 |
| `tx_host_load` | stall | SOF pin to EOF pin | 120 | 44 | 44 | 44 | 44 | 0 | 1320.0 | 59 | 15 |
| `rx` | nominal | Trigger to EOF pin | 100 | 46 | 46 | 46 | 46 | 0 | 1380.0 | n/a | n/a |
| `loopback` | nominal | Lane 0 SOF pin to lane 1 EOF pin | 120 | 48 | 48 | 48 | 48 | 0 | 1440.0 | 59 | n/a |
| `cross_trigger` | cross-lane trigger | Trigger to lane 1 pin | 100 | 2 | 2 | 2 | 2 | 0 | 60.0 | n/a | n/a |
| `pin_forward` | cross-lane trigger | Trigger to lane halt | 100 | 6 | 6 | 6 | 6 | 0 | 180.0 | n/a | n/a |
| `crc` | nominal | Frame start to verdict pin | 100 | 664 | 664 | 664 | 664 | 0 | 19920.0 | n/a | n/a |
| `crc_errors` | error injection | Frame start to verdict pin | 100 | 664 | 664 | 664 | 664 | 0 | 19920.0 | n/a | n/a |
| `crc_starved` | stall | Frame start to frame end | 40 | 770 | 934 | 1144 | 1144 | 374 | 34320.0 | n/a | n/a |
| `wire_format` | error injection | Preamble edge to accept pin | 50 | 304 | 304 | 304 | 304 | 0 | 9120.0 | n/a | n/a |

- `tx_burst`: 64 clocks per frame is exactly 8 bits of 8 clocks, so the data pin never idles. The gap is the marker pin only.
- `tx_host_load`: Random host commands and FIFO back-pressure during every frame.
- `crc`: 0 of 100 frames rejected; verdict 22 clocks after the frame ends.
- `crc_errors`: 100 of 100 frames rejected; verdict 22 clocks after the frame ends.
- `crc_starved`: Host sends the second payload byte late, so PULL stalls. Not cut-through; jitter is expected.
- `wire_format`: Good, bad SFD, bad length, bad CRC, good: only the two good frames are timed.
<!-- bench:end -->

`crc_starved` is there to show the other side: a program that waits for the host
is only as steady as the host.

## What this budget does not claim

- `WAIT`-based UART/SPI start detect is data-dependent. Use it for protocol
  edges, not for a fixed tail-latency contract.
- A full LibreLane harden of this change was not run on the development VM.
  CI later hardened merge commit `63b42d5`.
- Hardcaml equivalence is out of scope for this note.
