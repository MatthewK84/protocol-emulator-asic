# Zybo Z7-20 loopback build

Runs the unmodified chip RTL on a Digilent Zybo Z7-20 (`xc7z020clg400-1`). The eight
SRAM macros become block RAM and nothing else in `src/` changes. After power-up
the board loads seven programs over the host SPI port, reads every word back, runs them,
and shows the verdict on an LED. The first six use jumper wires. The seventh talks I2C to a
real part: the SSM2603 audio codec that Digilent soldered to the board.

**Status: passed on the board on December 30, 2026**, at 60 MHz.
[results/README.md](results/README.md) has the photos, the recordings, and what went wrong first.
The wrapper also passes in simulation and fails when a jumper or the test ROM is missing.

![The board with both wires fitted: LD6 is green, and LD0 to LD2 are lit](../../docs/images/board-pass.jpg)

## You need

- Vivado with Zynq-7000 support. The free edition covers this part.
- Python 3.10 or newer on the path that Vivado sees, as `python3`, `python`, or `py`. On Windows,
  type `python` where this page says `python3`.
- Two male-to-male jumper wires for the Pmod sockets.
- Optional: a logic analyzer.

## Build and load

```sh
cd fpga/zybo-z7-20
vivado -mode batch -source build.tcl -tclargs 60        # or 33
vivado -mode batch -source program.tcl -tclargs 60
python3 report.py build/60
```

The script stops before the bitstream if timing fails or the test ROM did not load. An FPGA is slower than the
ASIC in some paths, so if 60 MHz fails, build 33 and use that in the next command
too. Set JP5 to JTAG and JP6 to match your power source: USB for the cable in J12, WALL for a
supply in J17. If the board resets while on USB, the port gives too little current.

## Wire it

The FPGA forgets its bitstream at power-off, so wire the board before you load it, or
load it again afterward. Power the board off first. Use Pmod JE only: it is the one PL port with 200 ohm
series resistors, so a wiring slip will not short two drivers.

| Wire | Signals | Used by |
| --- | --- | --- |
| JE1 to JE7 | `uio[0]` to `uio[4]` | UART, wire frame |
| JE2 to JE3 | `uio[1]` to `uio[2]` | SPI MOSI to MISO |

Look into the holes of JE with the board edge toward you. The top row, from left to right, is
3.3 V, ground, 4, 3, 2, 1. The bottom row is 3.3 V, ground, 10, 9, 8, 7. So JE1 is at the top right, and JE7
is right below it.

JE pins 1 to 4 are `uio[3:0]` and pins 7 to 10 are `uio[7:4]`. Pins 5 and 11 are
ground, and 6 and 12 are 3.3 V. Never connect a 5 V signal.

## Run it

Set SW0 and SW1 down, then press BTN0. The test takes about 7 ms.

| LD6 | Meaning |
| --- | --- |
| Blue | Running |
| Green | All seven passed; LD0, LD1, and LD2 are lit (the number 7) |
| Red | Failed; LD0 to LD3 show the test number in binary, or 0 if the test ROM is empty |

| Test | Program | Checks |
| --- | --- | --- |
| 1 | `uart_loop` | Lane 0 `uart_tx` to lane 1 `uart_rx`, bytes `00 FF A7 55` |
| 2 to 5 | `spi_mode0` to `spi_mode3` | MOSI looped to MISO, bytes `C3 5A` |
| 6 | `wire_frame` | Two good frames accepted, three bad ones rejected |
| 7 | `i2c_regs` | Resets the audio codec, reads its line volume register (`0x097` in the data sheet), writes `0x01F`, and reads that back |

Test 7 is the one that matters most. The part on the other end was made by another company,
and the value it must answer comes from its data sheet. It needs no wires, and the
codec's outputs stay muted.

Checklist:

- [ ] Wired: LD6 goes green and LD0, LD1, and LD2 are lit.
- [ ] Remove JE1-JE7 and press BTN0: red, LEDs show 1. The lights change only when you press
      BTN0, so press it after every wire you move.
- [ ] Refit it, remove JE2-JE3, press BTN0: red, LEDs show 2.
- [ ] Refit both, raise SW1, and press BTN0: the test repeats and LD6 stays green. LD0 to
      LD3 count every 1024 passes. The count stops at 65,535 passes, after about 7 minutes at
      60 MHz or 13 at 33 MHz. Then all four stay lit. Any failure stops the run and turns LD6 red.
- [ ] Optional: save a logic analyzer capture of JE1 to JE4 during a run.

The two removals matter. They show that green depends on real pins.

## Capture traces

- **Logic analyzer:** probe JE1 to JE4 and a ground pin. At 60 MHz a UART bit is
  16 clocks (267 ns), so sample at 100 MS/s or faster.
- **ILA**, Vivado's built-in logic analyzer. It records 32,768 clocks of every pin, enough
  for the whole conversation with the audio codec. Close any other program that uses the
  board, and leave both wires in with SW0 and SW1 down.

  ```sh
  vivado -mode batch -source build.tcl -tclargs 60 ila   # into build/60-ila
  vivado -mode batch -source capture.tcl                 # press BTN0 when it asks, twice
  python3 decode_capture.py build/60-ila                 # needs sigrok-cli
  ```

  `capture.tcl` saves `uart.csv` and `codec.csv`. `decode_capture.py` hands the samples to
  sigrok, which must read `00 FF A7 55` from the wire and the codec's own answers from its
  bus. It also counts the clocks on which the codec, not the chip, held the data line low.
  `sim/compare_capture.py build/60-ila` compares the chip's outputs with the simulation.

## Drive it from a real SPI host

Raise SW0 to hand the host port to Pmod JB. LD6 turns blue, and LD0 to LD3 show
READY, L0_HALTED, L1_HALTED, and TRIG_ANY. JB has **no** series protection: 3.3 V
signals only, and connect ground first.

| JB pin | Signal | Direction |
| --- | --- | --- |
| 1 | `HOST_CS_N` | in |
| 2 | `HOST_MOSI` | in |
| 3 | `HOST_MISO` | out |
| 4 | `HOST_SCK` | in |
| 7 | `HOST_RUN` | in |
| 8 | `HOST_STEP` | in |
| 9 | `EXT_TRIG` | in |
| 10 | `HOST_READY` | out |

Keep SCK at or below 6 MHz with the 60 MHz build, or 3.3 MHz with the 33 MHz build.
This mode is the better evidence, because the host clock is then unrelated to the
chip clock.

## What a pass does and does not show

It shows that the RTL runs from real pins, and in JB mode that it accepts an
unsynchronized host. In the self-test the drivers and receivers share one clock. No
FPGA result says anything about ASIC timing, SRAM behavior, or power-up state.

## Record results

[results/README.md](results/README.md) holds the last run. After a new one, update it and the photos.
Cover the MAC address label first. `report.py`
prints the table for it. The script copies numbers from Vivado's reports and exits with an
error if one is missing.

## Without Vivado

```sh
python3 sim/run_sim.py          # wired, repeated, each part missing, and an empty ROM
python3 check.py Zybo-Z7-Master.xdc   # the argument is optional
```

Pin numbers come from Digilent's `Zybo-Z7-Master.xdc` and from Table 16.1 of the Zybo
Z7 reference manual. The 125 MHz clock comes from the Ethernet PHY and stops while
the PHY is in reset, so the design holds `eth_rst_b` high.
