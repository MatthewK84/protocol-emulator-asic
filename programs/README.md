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
| `eth_tx_10m.s` | Sends whole 10BASE-T frames at 10 Mbps from the TX packet buffer |
| `eth_rx_10m.s` | Keeps every byte of a 10 Mbps frame in the RX packet buffer |
| `i2c_regs.s` | I2C controller at 400 kHz: register reads, repeated START, clock stretching |
| `spi_target.s` | SPI target that answers like a serial flash, modes 0 and 3 |
| `swd.s` | SWD debug probe: line reset, register reads and writes, parity |
| `ps2_keyboard.s` | PS/2 keyboard, both directions |
| `ws2812.s` | WS2812 LED strip at 800 kbit/s |
| `onewire.s` | 1-Wire controller: reset, write, read, CRC-8 check |
| `can.s` | CAN 2.0A at 500 kbit/s: arbitration, bit stuffing, CRC-15, acknowledge |
| `t55xx.s` | T55xx RFID tag writer; the chip makes the 125 kHz field ([picked by the draw](../docs/random-draw.md)) |
| `em4305.s` | EM4305 RFID tag writer; the chip makes the 125 kHz field (picked by the draw) |
| `mdio.s` | Ethernet PHY control at 2.5 MHz: reads and writes, clauses 22 and 45 (picked by the draw) |
| `st7735.s` | ST7735 color display at 15 MHz (picked by the draw) |
| `usb_power_delivery.s` | USB Power Delivery transmitter: 4b5b, CRC-32, biphase mark (picked by the draw) |
| `frame_guard.s` | Forwards an order while the other lane checks it and can stop it ([frame guard](../docs/frame-guard.md)) |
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

| Program | Clocks per bit | Rate | Words, lane 0 + lane 1 |
| --- | ---: | ---: | ---: |
| `usb_ls.s` | 40 | 1.5 Mbps, exact | 110 + 79 |
| `jtag_idcode.s` | 35 per TCK | 1.71 MHz TCK | 64 + 89 |
| `eth_10baset.s` | 40 | 1.5 Mbps, not 10 | 97 + 69 |
| `eth_10baset_rx.s` | 6 | 10 Mbps | 83 + 0 |
| `eth_tx_10m.s` | 6 | 10 Mbps | 227, one lane |
| `eth_rx_10m.s` | 6 | 10 Mbps | 105, one lane |

The first four fit both lanes into one 256-word image. The last two are loaded into one
lane each with `WR_IMEM_LANE`, so both can run at the same time.

`toolchain/tests/{usb,jtag,ethernet}.rs` compares each program with a separate model of
the standard, `test/test_protocols.py` repeats the main cases on the RTL and netlist
pins, and `scripts/diff_cosim.py` checks RTL, Hardcaml and Rust clock by clock. None of
them has run against a real USB, JTAG or Ethernet device.

A single `TX_PUSH` takes 24 SCK cycles. At the recommended 5 clocks per SCK phase that is
about 260 clocks, enough for the 40-clock programs (320 clocks per byte). A 10 Mbps
transmitter needs a byte every 48 clocks, so it uses the
[packet buffer](../docs/architecture.md#packet-buffers). The status byte has no TX-full
flag, and a push into a full FIFO is lost and sets a fault, so the host must pace its pushes.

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

`swd.s` is the two-wire version for Cortex-M parts.

### Ethernet

`eth_10baset.s` does everything a transmitter and receiver do at the bit level: preamble,
SFD, Manchester coding, FCS, the end-of-frame level, the 96-bit gap, and link pulses.
At 40 clocks per bit no commercial 10BASE-T device will talk to it.

`eth_10baset_rx.s` runs at the real rate. It has 6 clocks per bit, resynchronizes on
every bit, and accepted a 1518-byte frame at every phase tested with the clock 333 ppm
off either way. For each frame it reports the FCS verdict and the length, and it keeps up with
minimum-size frames at the minimum gap. It does not report the frame's bytes.

`eth_tx_10m.s` and `eth_rx_10m.s` move whole frames at the real rate through the packet
buffers. The sender adds the preamble, SFD, and FCS. The receiver keeps every byte, then adds
a good or bad mark and the length. To use them:

1. Load each program into its lane. Lane 1 starts at address 128, so a program that runs
   there needs `jmp 0` (`0x5000`) in word 128. The receiver leaves that word free. The
   sender does not, so it runs on lane 0.
2. Set CRC-32 on each lane ([settings](../docs/framing-latency.md)). The sender and the
   receiver use different final XOR values.
3. `BUF_CFG` with a start level of 48 (384 bytes).
4. `ENG_RST`, `START`, and `HOST_RUN`.
5. One `TX_BURST` per frame: length mod 256, length divided by 256 and rounded up, then the
   frame from the destination address to the end of the padding.
6. `RD_LEVEL` and `RX_BURST` to collect a frame. Each byte arrives with its bits reversed.

Not included: collision detection, automatic replies, and anything outside the chip.

**Never wire these pins to an RJ45.** A 10BASE-T line is a transformer-coupled
differential pair of about ±2.5 V, and some cables carry 48 V power. Needed in between:

- magnetics (isolation transformer and filter) at the connector, with 100 Ω termination
- a differential receiver with 3.3 V output for receive, and a differential driver for
  transmit, enabled by `P1`
- a clock within ±100 ppm. IEEE 802.3 sets that limit for the transmitter. The measured
  demo board's RP2350 clock was +92 ppm, too close to rely on, so use a ±50 ppm or better
  oscillator on `clk` for anything that transmits

## Protocol library

These run at the real speed of each protocol. Every file header lists the bytes the host
sends and gets back.

| Program | Rate | Words | What it does not do |
| --- | ---: | ---: | --- |
| `i2c_regs.s` | 400 kHz | 89 | More than one controller on the bus |
| `spi_target.s` | up to 2 MHz | 55 | Read data from memory; it only identifies itself |
| `swd.s` | about 2 MHz | 108 | Retry after a WAIT reply; it reports it and stops |
| `ps2_keyboard.s` | 12.5 kHz | 104 | Key repeat, which the host processor would send |
| `ws2812.s` | 800 kbit/s | 15 | |
| `onewire.s` | standard speed | 69 | Overdrive speed, search |
| `can.s` | 500 kbit/s | 92 + 84 | 29-bit identifiers, remote frames, error frames, automatic retry |
| `t55xx.s` | 125 kHz field | 44 | Read a tag; the host adds the opcode and address bits |
| `em4305.s` | 125 kHz field | 48 | Read a tag; the host adds the parity bits |
| `mdio.s` | 2.5 MHz | 66 | |
| `st7735.s` | 15 MHz | 28 | Read from the display |
| `usb_power_delivery.s` | 300 kbit/s | 143 + 3 | Receive, so it cannot see the answer to a message |

The last five were [picked by a public random number](../docs/random-draw.md).

How each one is checked (`test/test_library.py`, and `test/test_rfid.py` for the two tag writers):

1. It talks to a device model written from the protocol's own rules, which fails on wrong
   timing, parity, or CRC.
2. The pins are recorded, and [sigrok](https://sigrok.org), a logic analyzer tool that shares
   no code with this repository, must decode exactly what was sent
   (`scripts/sigrok_check.py`).
3. The same program with one planted mistake (`test/faults/`) must fail step 2.

Wiring notes:

- **3.3 V only.** PS/2 and WS2812 parts usually run at 5 V and need a level shifter.
- **Pull-ups:** I2C, 1-Wire, and PS/2 lines are only ever pulled low by the chip. Each needs
  a pull-up resistor to 3.3 V.
- **CAN needs a transceiver** such as the SN65HVD230. Lane 0 `P0` and lane 1 `P1` both
  drive its TXD through an AND gate, and RXD goes to lane 0 `P1` and lane 1 `P0`.
- **RFID needs a coil driver.** `P0` is a logic signal for a driver stage and a coil tuned to
  125 kHz. Never connect the coil to the pin.
- **USB-C needs a line driver on CC.** The signal there swings 1.1 V with slow edges. A 3.3 V pin
  is too strong and too fast for it.
- **MDIO** needs a pull-up of about 1.5 kΩ. Check that the PHY uses 3.3 V.

sigrok also reads back `uart_tx.s`, `spi_mode0.s` to `spi_mode3.s`, `usb_ls.s`, and `jtag_idcode.s`,
and refuses a copy of each with one planted mistake. It has no 10 Mbps Ethernet decoder.

On the Zybo Z7-20 board, `uart_loop`, the four SPI modes, `wire_frame`, and `i2c_regs` have run through
real pins. Only `i2c_regs` has talked to a part we did not make, the
[audio codec](../fpga/zybo-z7-20/results/README.md). The others have not met a real device yet.

## Other notes

- **I2C** needs external pull-ups to 3.3 V on the Pmod. The ASIC pins are push-pull capable. Open-drain is created by driving 0 and releasing with `OE`.
