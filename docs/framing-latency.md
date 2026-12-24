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
| Board pin capture | `pe_sync2` | 2 | `src/pe_sync2.v` lines 16-26: `stage0` then `stage1`, `sync_out = stage1` |
| Top-level `ui_in` / `uio_in` | `tt_um_matthewk84_dual_pin_cpu` | included above | `src/project.v` lines 25-43 |
| Instruction fetch align | `pe_imem` | 0 extra once running | `src/pe_imem.v` lines 32-45: next PC captured on the falling edge |
| RUN to first execute | `pe_core` | 1 after `HOST_RUN` is already synchronized | `src/pe_core.v` lines 136-141: `fetch_valid` |
| Decode | `pe_decode` | 0 (combinational) | `src/pe_decode.v` |
| Single-cycle execute | `pe_lane` | 1 | `src/pe_lane.v` lines 331+, `ST_EXEC` |
| Pin drive | `pe_lane` / `pe_core` | 0 after the execute edge | `src/pe_lane.v` `pin_out`; `src/pe_core.v` lines 254-255 `uio_out` / `uio_oe` combinational from registered pins |
| Cross-lane SET | `pe_lane` then `pe_trig` | 1 to raise the held line | `src/pe_lane.v` TRIG SET; `src/pe_trig.v` lines 21-29 |
| Cross-lane WAIT | `pe_lane` | 2 minimum if the line is already high | `src/pe_lane.v` lines 438-447 and TRIG WAIT at line 578 |
| EXT_TRIG | `pe_sync2` + `pe_trig` | 2 sync + 1 trig register | `src/project.v` `s_ui5`; `src/pe_trig.v` line 25 |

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
| `WAIT` | `src/pe_lane.v` lines 405-416 and 497-510 | Retires on the pin event or on watchdog expiry |
| `DELAY` with X / `{Y,X}` | `src/pe_lane.v` `delay_value` | Count comes from a register |
| FIFO back-pressure | `src/pe_lane.v` lines 418-436 and 546-565; `src/pe_fifo.v` lines 29-33 | Default `PULL`/`PUSH` enters `ST_FIFO` while TX is empty or RX is full |
| `TRIG WAIT` | `src/pe_lane.v` lines 438-447 | Duration depends on when the other lane or `EXT_TRIG` raises the line |
| `SYNC EDGE` | `src/pe_lane.v` `ST_SYNC` | Waits for `pe_edge_sync` |
| `JMP PIN` / `JMP NPIN` | `src/pe_lane.v` `jmp_take` | Still one cycle, but the next PC depends on a pin |
| Host SPI | `host_loader` | Bit time depends on `HOST_SCK`, and is off the pin datapath |

`pe_watchdog` now arms only after `load` (`src/pe_watchdog.v` line 23). Reset
count 0 is not treated as expired, so the first `WAIT` / `FIFO` / `TRIG` /
`SYNC` stall cycle cannot retire immediately.

## Cut-through mode

`CFG` index 2 (`PE_CFG_CUTTHRU` in `src/pe_isa.vh` line 90) sets `cutthru`.

In that mode a `PUSH`/`PULL` that cannot complete retires in one cycle with
`tmo_flag` set and never enters `ST_FIFO` (`src/pe_lane.v` lines 557-560).
Formal assertions require `cutthru -> !fifo_stall` (`src/pe_lane.v` lines
668-670 and `src/pe_core.v` lines 264-268).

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

## What this budget does not claim

- `WAIT`-based UART/SPI start detect is data-dependent. Use it for protocol
  edges, not for a fixed tail-latency contract.
- A full LibreLane harden of this change was not run on the development VM.
  CI later hardened merge commit `63b42d5`.
- Hardcaml equivalence is out of scope for this note.
