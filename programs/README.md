# Example programs

These are protocol programs for the Dual-Engine Pin CPU v2. The protocol lives
in the instruction stream; the silicon only supplies pin, timing, FIFO, CRC,
and trigger primitives.

| File | Role |
| --- | --- |
| `uart_tx.s` / `uart_rx.s` | 8N1 UART on lane 0 |
| `spi_mode0.s` .. `spi_mode3.s` | SPI controller, all four modes |
| `i2c_write.s` | Open-drain I2C write, simulation speed; the header gives the delays for a real bus |
| `i2c_400k_note.s` | Address phase only, simulation speed; how to reach 400 kHz |
| `crc_frame.s` | Host-configured CRC over one byte |
| `cross_trigger.s` | Lane 0 sets trigger 0; lane 1 waits and timestamps |
| `usb_ls.s` | Low-speed USB packets: lane 0 sends, lane 1 receives |
| `jtag_idcode.s` | JTAG probe on lane 0, target TAP on lane 1 |
| `eth_10baset.s` | 802.3 frames with Manchester coding at a scaled rate, both directions |
| `eth_10baset_rx.s` | 10BASE-T frame check and length at the full 10 Mbps, receive only |
| `wire_frame.s` | Dual-lane binary wire-format TX/RX with SFD lock, CRC-8, and timestamps |
| `wire_frame_tx.s` | Lane 0 wire-format transmitter used by `wire_frame.s` |

Assemble with:

```sh
cd toolchain
cargo run -- assemble ../programs/uart_tx.s -o ../programs/uart_tx.hex
```

## USB, JTAG and Ethernet

Rates are for the 60 MHz hardened clock. The bit time is a fixed number of clocks, so
another clock scales every rate.

| Program | Clocks per bit | Rate | Words, lane 0 + lane 1 (128 each) |
| --- | ---: | ---: | ---: |
| `usb_ls.s` | 40 | 1.5 Mbps, exact | 110 + 79 |
| `jtag_idcode.s` | 35 per TCK | 1.71 MHz TCK | 64 + 89 |
| `eth_10baset.s` | 40 | 1.5 Mbps, not 10 | 97 + 69 |
| `eth_10baset_rx.s` | 6 | 10 Mbps | 83 + 0 |

`toolchain/tests/{usb,jtag,ethernet}.rs` compares each program with a separate model of
the standard, `test/test_protocols.py` repeats the main cases on the RTL and netlist
pins, and `scripts/diff_cosim.py` checks RTL, Hardcaml and Rust clock by clock. None of
them has run against a real USB, JTAG or Ethernet device.

The host sends one FIFO byte in 24 SCK cycles. At the recommended 5 clocks per SCK phase
that is about 260 clocks, which is why both 40-clock programs can be fed (320 clocks per
byte) and a 10 Mbps transmitter cannot (48). The status byte has no TX-full flag, and a
push into a full FIFO is lost and sets a fault, so the host must pace its pushes.

### Low-speed USB

Host setup is CRC-5 for tokens or CRC-16 for data on both lanes
([CRC settings](../docs/framing-latency.md)). The file header lists the FIFO bytes.

What it does: SYNC, NRZI, a zero stuffed after six ones, CRC, two bits of SE0, and
keep-alives on the way out. On the way in it follows a clock up to 2 % off (the standard
allows 1.5 %), removes stuffed zeros, and reports a bad CRC or a seventh one.

What it does not do: answer a packet by itself. A device must reply within 6.5 to 7.5 bit
times, and here the host processor makes that decision over SPI, so this is a packet
generator and checker, not a USB device.

Wiring, before this goes near a real bus ([circuit and BOM](../hardware/pmod/README.md)):

- **Use a USB transceiver.** Low speed needs 75 to 300 ns edges, and the chip's outputs
  are much faster. Lane 0 `P2` is its active-low output enable. D- also moves one clock (16.7 ns) after D+, so each transition
  passes through SE0 or SE1 for that long.
- **3.3 V only.** The data lines swing 0 to 3.3 V. VBUS is 5 V. Never connect VBUS, or
  anything pulled up to it, to a chip pin: the inputs are not 5 V tolerant, and current
  through their clamp diodes can destroy the chip and the demo board.
- **Pull-up:** a low-speed device pulls **D-** to 3.3 V through 1.5 kΩ. On D+ it would
  announce full speed. Never pull up to 5 V. Hosts have 15 kΩ to ground on both lines.
- **Series resistors:** 33 Ω 1 % in each line, next to the transceiver (TUSB1106 datasheet).
- **ESD:** put a low-capacitance USB protection array at the connector, before the resistors.

### JTAG

| Signal | Probe, lane 0 | Target, lane 1 |
| --- | --- | --- |
| TCK | `uio[0]` out | `uio[4]` in |
| TMS | `uio[1]` out | `uio[5]` in |
| TDI | `uio[2]` out | `uio[6]` in |
| TDO | `uio[3]` in | `uio[7]` out |

To loop the lanes together, wire each row. To read a real part: load the program, push
the IR length and the IDCODE opcode, start lane 0, and pop four bytes, low byte first.
A Cortex-M debug port takes 4 and `0x0E`, a Xilinx 7-series FPGA 6 and `0x09`. An
all-ones or all-zeros result means TDO is not connected or the target has no power.

The target must run its JTAG pins at **3.3 V**. That is the limit of the demo board's
pins, and a 1.8 V part needs a level shifter. Connect grounds first, and do not
power the target from the chip's pins. The probe assumes one device in the chain.

SWD is not included. Its turnaround is `OE` on the data pin.

### Ethernet

`eth_10baset.s` does everything a transmitter and receiver do at the bit level: preamble,
SFD, Manchester coding, FCS, the end-of-frame level, the 96-bit gap, and link pulses.
At 40 clocks per bit no commercial 10BASE-T device will talk to it.

`eth_10baset_rx.s` runs at the real rate. It has 6 clocks per bit, resynchronises on
every bit, and accepted a 1518-byte frame at every phase tested with the clock 333 ppm
off either way. For each frame it reports the FCS verdict and the length, and it keeps up with
minimum-size frames at the minimum gap. It does not report the frame's bytes.

A lane can also transmit at 10 Mbps, but the host SPI link cannot supply the bytes, so that
program is a test (`toolchain/tests/eth_tx_10m.s`) and not in this directory.

**Never wire these pins to an RJ45.** A 10BASE-T line is a transformer-coupled
differential pair of about ±2.5 V, and some cables carry 48 V power. Needed in between:

- magnetics (isolation transformer and filter) at the connector, with 100 Ω termination
- a differential receiver with 3.3 V output for receive, and a differential driver for
  transmit, enabled by `P1`
- a clock within ±100 ppm. IEEE 802.3 sets that limit for the transmitter. The measured
  demo board's RP2350 clock was +92 ppm, too close to rely on, so use a ±50 ppm or better
  oscillator on `clk` for anything that transmits

## Other notes

- **PS/2**: clock and data are open-drain. Inhibit by driving clock low (`OE=1`). Sample data on the falling clock with `WAIT fall`. PS/2 devices are 5 V, so level shifting is required.
- **I2C** needs external pull-ups to 3.3 V on the Pmod. The ASIC pins are push-pull capable. Open-drain is created by driving 0 and releasing with `OE`.
