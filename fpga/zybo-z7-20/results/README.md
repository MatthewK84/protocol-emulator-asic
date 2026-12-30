# Board results

**All checks passed on December 30, 2026**, on a Zybo Z7-20 Rev. D at 60 MHz.

| All seven tests pass | JE1-JE7, yellow, removed | JE2-JE3, green, removed |
| --- | --- | --- |
| ![LD6 green, LD0 to LD2 lit](../../../docs/images/board-pass.jpg) | ![LD6 red, LD0 lit](../../../docs/images/board-no-yellow.jpg) | ![LD6 red, LD1 lit](../../../docs/images/board-no-green.jpg) |

The pictures are frames of the author's video. The label with the board's network address is covered.

| Check | Result |
| --- | --- |
| Wired: LD6 green, LD0 to LD2 lit | Pass |
| JE1-JE7 removed: red, LEDs show 1 | Pass |
| JE2-JE3 removed: red, LEDs show 2 | Pass |
| SW1 up: repeat until the counter is full | Pass: 65,535 passes with LD6 green |
| Recording of the UART test | Pass: `00 FF A7 55` read by sigrok on the far end of the wire |
| Recording of the codec test | Pass: the codec answers `0x097` after a reset, and `0x01F` after the write |

The repeat run agrees with the simulation. On video the pass count goes up by 1,024 every
6.7 seconds. In simulation one pass takes 6.517 ms, and 1,024 of them take 6.67 seconds.

## The recordings

[`uart.csv`](uart.csv) and [`codec.csv`](codec.csv) are the files that Vivado wrote on the
laptop, unchanged. Each holds 32,768 clocks of all 40 signals between the chip and the board, 546 µs.
Vivado's built-in logic analyzer took them inside the FPGA. You can check them without a board:

```sh
python3 fpga/zybo-z7-20/decode_capture.py fpga/zybo-z7-20/results   # sigrok reads them
python3 fpga/zybo-z7-20/sim/compare_capture.py                      # against the simulation
```

- **UART:** the chip's outputs match the simulation on all 32,768 clocks. The far end of the wire
  follows one clock later. The simulated wire has no delay.
- **Codec:** the outputs make the same 362 changes in the same order. Each SCL pulse is one clock
  longer than in the simulation, because the real wire rises more slowly, and the program waits for it.
- **The codec's own answers:** it held SDA low for 4,866 clocks, 81 µs, while the chip was not
  driving the line. Without a codec, the same count in simulation is zero.

CI runs both commands on every push.

## The build

| Item | Value |
| --- | --- |
| Commit | `a6087d4` |
| Vivado version | 2025.2 |
| Power source | USB |

The recordings need a second build with the logic analyzer added (`build.tcl` from commit `225cd7d`,
option `ila`). The chip's source is the same. The table shows the first build, which ran the
other checks:

| Measurement | Value |
| --- | --- |
| LUT | 2302 of 53200 |
| FF | 1279 of 106400 |
| BRAM tile | 6 of 140 |
| WNS(ns) | 4.021 |
| TNS(ns) | 0.000 |
| WHS(ns) | 0.043 |
| THS(ns) | 0.000 |

## What went wrong first

- The first load attempt crashed the Windows laptop. A later one worked. The cause is not known.
- On the first good load, LD6 stayed blue and BTN0 did nothing. A small test design,
  [`boardcheck`](../boardcheck/), showed that the clock was healthy. After the switches had been
  moved and the same bitstream loaded again, it passed. A poor contact in SW0 would explain
  this, but that is not proven.
- The two removal checks needed a second try. BTN0 was not pressed after the wire came out, so the
  light still showed the result from before.
