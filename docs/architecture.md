# Dual-Engine Pin CPU v2 architecture

## Why this shape

A protocol emulator has to hit pin timing that a general MCU bit-bang loop often
misses, while remaining reprogrammable after fabrication. The design therefore
puts the protocol in software and keeps the silicon to a small set of
cycle-exact primitives: drive a pin, release a pin, sample a pin, wait, delay,
shift, and move bytes to or from the host.

Two identical lanes each have their own instruction SRAM so a controller and a target,
or two unrelated low-speed protocols, can run at the same time. Cross-lane
triggers replace ad-hoc GPIO handshakes between those programs.

## Block diagram

![Dual-Engine Pin CPU v2 architecture](images/architecture-block-diagram.png)

Each lane contains a register file, ALU, watchdog, CRC engine, edge-sync helper,
and TX/RX FIFOs of depth 4. Two 1,536-byte packet buffers, one for each direction, can each
sit in front of one lane's FIFO ([below](#packet-buffers)).

Lane 0 resets to PC 0. Lane 1 resets to PC 128.

## Pinout

![Tiny Tapeout pinout and host reload](images/pinout-host-reload.png)

| Pin | Name | Role |
| --- | --- | --- |
| ui[0] | HOST_SCK | Host serial clock, sampled by the core clock |
| ui[1] | HOST_CS_N | Host chip select, active low |
| ui[2] | HOST_MOSI | Host data in |
| ui[3] | HOST_RUN | High while engines may execute |
| ui[4] | HOST_STEP | Each rising edge runs one clock when RUN is low |
| ui[5] | EXT_TRIG | Sets trigger line 0 |
| ui[6] | SPARE_IN0 | Reserved input |
| ui[7] | SPARE_IN1 | Reserved input |
| uo[0] | HOST_MISO | Host data out |
| uo[1] | HOST_READY | Loader idle |
| uo[2] | L0_HALTED | Lane 0 halted |
| uo[3] | L1_HALTED | Lane 1 halted |
| uo[4] | L0_RX_READY | Lane 0 RX FIFO nonempty |
| uo[5] | L1_RX_READY | Lane 1 RX FIFO nonempty |
| uo[6] | TRIG_ANY | Any trigger line high |
| uo[7] | HEARTBEAT | Cycle-counter bit |
| uio[3:0] | L0_P0..P3 | Lane 0 protocol pins |
| uio[7:4] | L1_P0..P3 | Lane 1 protocol pins |

`ena=0` drives all outputs and output enables to 0 at once. Reset is synchronous:
`rst_n=0` clears the protocol pins and their enables on the next rising clock
edge, and `uo_out` then reads `0x0E` (ready, both lanes halted).

## 16-bit ISA

![16-bit instruction encoding map](images/isa-encoding-map.png)

Instruction word: `[15:11] opcode`, `[10:0] payload`.

| Opcode | Mnemonic | Encoding summary |
| --- | --- | --- |
| 0x00 | NOP | payload 0 |
| 0x01 | SET | `[10:9]` pin, `[8]` value |
| 0x02 | OUT | `[10:9]` pin, `[8]` 0=LSB / 1=MSB, shifts OSR |
| 0x03 | OE | `[10:9]` pin, `[8]` output enable |
| 0x04 | IN | `[10:9]` pin, `[8]` direction, shifts ISR |
| 0x05 | WAIT | `[10:9]` mode, `[8:7]` pin, `[6]` polarity; timeout from WDH:WDL |
| 0x06 | DELAY | `[10]`=0: `[7:0]` count, or `[9:8]` = 1 for X, 2 for `{Y,X}`. `[10]`=1: drive pin `[9:8]` to `[7]`, count `[6:0]` |
| 0x07 | LDI | `[10:8]` register, `[7:0]` immediate |
| 0x08 | MOV | `[10:8]` dest, `[7:5]` source |
| 0x09 | ALU | `[10:8]` op, `[7:5]` register, `[4:0]` immediate |
| 0x0A | JMP | `[10:8]` condition, `[7:0]` address |
| 0x0B | DJNZ | `[10:8]` register, `[7:0]` address |
| 0x0C | FIFO | `[10]` 0=PUSH ISR to RX, 1=PULL TX to OSR |
| 0x0D | TRIG | `[10]` 0=set/clear, 1=wait; `[9:8]` id; `[7]` clear |
| 0x0E | CRC | `[10:9]` init / step ACC / step pin / read; `[8:7]` pin |
| 0x0F | TSCAP | capture the 16-bit cycle counter |
| 0x10 | SYNC | edge, NRZI, stuff, Manchester, majority helpers |
| 0x11 | HALT | stop the lane |
| 0x12 | CFG | `[10:8]` index, `[7:0]` value |
| 0x13 | GET | `[10:8]` dest, `[7:5]` status/timestamp/CRC/FIFO |

Registers: ACC, X, Y, OSR, ISR, CNT, WDL, WDH.

WAIT, FIFO, TRIG WAIT, and SYNC EDGE are bounded by the 16-bit watchdog. A
programmed timeout of 0 means 65536 cycles. DJNZ is bounded by the 8-bit
register it decrements.

Illegal opcodes halt the lane and raise a fault.

`SYNC` has three kinds of helper:

- `RST`, `EDGE`, and `MAJ` use history that advances every clock.
- `NRZI Pn` and `MAN Pn` sample the pin and advance the line-code history once
  per executed instruction. Execute `NRZI` once per bit and `MAN` twice per bit,
  once in each half.
- `STUFF` does not sample. It reports on the bit the last `NRZI` decoded:
  ACC bit 0 is a stuff error (seventh one), bit 1 means drop this stuffed bit.

`NRZI` returns the decoded bit in ACC bit 0. The second `MAN` of a bit returns
the IEEE 802.3 data bit in ACC bit 0 and a code violation in bit 1.

## Host reload protocol

The host is a Mode-0, MSB-first SPI master. Hold each `HOST_SCK` phase for at
least 4 core clocks. `RD_IMEM` sets that floor because the reply has to come out
of the SRAM within one phase. An unsynchronized host should allow 5, which is
6 MHz at a 60 MHz core clock. A transaction is:

1. Drive `HOST_CS_N` low.
2. Send the opcode byte.
3. Send payload bytes.
4. Clock extra bytes when the command returns data.
5. Drive `HOST_CS_N` high.

| Opcode | Command | Payload |
| --- | --- | --- |
| 0x01 | ID | returns `D2 C2` |
| 0x02 | WR_IMEM | addr, data_hi, data_lo |
| 0x03 | RD_IMEM | addr, then two data bytes |
| 0x05 | RD_STAT | returns the status byte |
| 0x06 | TX_PUSH | lane, byte |
| 0x07 | RX_POP | lane, then one data byte |
| 0x08 | START | lane mask |
| 0x09 | HALT | lane mask |
| 0x0A | ENG_RST | none; resets both lanes, keeps IMEM, FIFOs, CRC and edge settings, and trigger lines |
| 0x0C | WR_CRC | lane, field, 4 data bytes |
| 0x0D | WR_EDGE | lane, config byte |
| 0x0E | RD_FAULT | returns fault sticky bits |
| 0x0F | TX_BURST | lane, then any number of TX bytes until CS_N rises |
| 0x10 | RX_BURST | lane, then one RX byte per byte clocked, until CS_N rises |
| 0x11 | BUF_CFG | control, start level; empties both packet buffers |
| 0x12 | RD_LEVEL | 0 for TX or 1 for RX, then two data bytes: `[15]` overflow, `[10:0]` bytes waiting |
| 0x13 | WR_IMEM_LANE | lane, addr, data_hi, data_lo |
| 0x14 | RD_IMEM_LANE | lane, addr, then two data bytes |

`WR_IMEM` writes the same word for both lanes, and `RD_IMEM` reads lane 0's copy.
`RX_BURST` returns zero when nothing is waiting, so read the level first.

Reload after power-down:

1. Select the tile (`ena=1`) and pulse `rst_n`.
2. Hold `HOST_RUN` low.
3. Confirm ID `0xD2C2`.
4. Write all 256 IMEM words. SRAM contents are undefined after power-up or
   power-down, so the host must load every word the program uses before START.
5. Configure CRC and edge-sync if the program uses them.
6. Push TX bytes, issue ENG_RST, START, then raise `HOST_RUN`.

CMOS5L flops do not power up at 0, so every state element is reset by `rst_n`.
Deselecting the tile removes power and loses IMEM contents, which is why the
reload sequence is mandatory.

## Packet buffers

Ethernet at 10 Mbps moves a byte every 48 clocks. The host needs 64 to deliver one, even in a
burst at the 4-clock SPI floor. A buffer that fills before the frame starts closes that gap.

There are two, one for TX and one for RX. Each is three SRAM macros and one output register,
1,537 bytes in total. That is enough for the longest standard frame, 1,514 bytes, plus the
two length bytes the transmit program reads. `BUF_CFG` puts each buffer in front of either
lane's 4-byte FIFO, or leaves it out. A lane program does not change: it still uses `PULL`
and `PUSH`.

| `BUF_CFG` control bit | Meaning |
| --- | --- |
| 0 | TX buffer on |
| 1 | TX buffer feeds lane 1 instead of lane 0 |
| 2 | RX buffer on |
| 3 | RX buffer takes from lane 1 instead of lane 0 |

The start level is in steps of 8 bytes. The TX buffer holds everything back until that many
bytes are in, or until the burst ends, and then runs until it is empty. A long frame needs a
start level of 48, which is 384 bytes: the host then stays ahead of the wire to the last byte.

A byte sent to a full TX buffer is lost and sets the host fault bit. When the RX buffer is
full, the overflow bit in `RD_LEVEL` is set and stays set until the next `BUF_CFG`.

## Clock

The hardened clock is 60 MHz: `CLOCK_PERIOD` is 16.66 ns in `src/config.json`, and
`info.yaml` sets `clock_hz` to 60000000. The demo board can supply that clock.

The first hardens stopped at 33.33 MHz because a falling-edge register sat in front of
the SRAM address pins, so the path from SRAM output through the next-PC logic had half a
cycle. The next PC now drives the address pins directly and the macro captures it on
the rising edge, so the same path has the whole cycle. The worst path still starts at a
program SRAM output. It now ends in lane 1's watchdog counter, where data arrives at
14.46 ns in the slow corner, 2.72 ns early.

This did not change the cycle count of any instruction or any pin path. Every latency in
[framing-latency.md](framing-latency.md) is the same number of clocks, and each clock is
16.66 ns instead of 30.

### Clock period sweep

`.github/workflows/sweep.yaml` hardened the same RTL at three periods. Every row has 0
setup and 0 hold violations in all three corners.

| Period | Setup slack slow | Setup slack typ | Setup slack fast |
| --- | ---: | ---: | ---: |
| 30.00 ns | +15.65 ns | +17.25 ns | +17.42 ns |
| 20.00 ns | +5.65 ns | +11.09 ns | +11.42 ns |
| 16.66 ns | +2.32 ns | +7.76 ns | +9.42 ns |

Worst hold slack is about +0.11 ns in the fast corner at every period, because hold does
not depend on the period. The corners are `nom_slow_1p08V_125C`, `nom_typ_1p20V_25C`, and
`nom_fast_1p32V_m40C`.

The earlier design, for comparison: `209f9a1` at 20 ns failed setup by 0.862 ns,
`8b83fc0` at 25 ns failed by 0.368 ns, and `075cc91` at 30 ns passed with 2.132 ns.

### Slew and capacitance

A second sweep compared repair settings at 16.66 ns, before the packet buffers were added.
All rows meet setup and hold.

| Setting | Setup slack slow | Slew violations slow / typ / fast | Cap violations |
| --- | ---: | --- | ---: |
| Default | +2.31 ns | 25 / 5 / 1 | 6 |
| Repair after global routing | +2.32 ns | 25 / 1 / 1 | 6 to 7 |
| Repair in the slow corner | +2.31 ns | 25 / 5 / 1 | 6 |
| 40 % repair margin | +2.19 ns | 17 / 3 / 0 | 4 |
| All three | +2.20 ns | 17 / 3 / 0 | 5 |

The design uses the 40 % margin (`DESIGN_REPAIR_MAX_SLEW_PCT` and
`DESIGN_REPAIR_MAX_CAP_PCT`). It costs 0.12 ns of setup slack.

Every remaining violation is on an SRAM macro pin:

- Slew: 26 pins in the slow corner, 10 typical, 1 fast. All are inputs: address, write data,
  and enables. The worst is a read enable of the RX buffer, 0.93 ns against a 0.595 ns limit.
  Their delay is inside the setup slack above.
- Capacitance: one data output of the TX buffer, 0.066 pF against a 0.064 pF limit.

The first layout with the packet buffers had 11 capacitance violations, up to 0.125 pF. The
two upper macros had their pins on the far side from the logic, so their outputs crossed the
whole macro. Turning them over fixed ten of the eleven.

### Illegal overlaps

Magic reports 159 illegal overlaps and `ERROR_ON_ILLEGAL_OVERLAPS` is 0. All are
`obsm4` against `metal4` at die y 77.355 to 83.475 in the lower row of macros and 228.085 to
234.205 in the upper one: the tile's Metal4 power stripes cross
a band that the SRAM LEF marks as blocked and the SRAM GDS leaves empty. LVS matches and
the full KLayout DRC in precheck passes on the real shapes.

## Instruction memory and SRAM plan

The flip-flop 256x16 memory did not route in the 8x4 tile. The instruction
memory is therefore two `RM_IHPSG13_1P_256x16_c2_bm_bist` macros, one per lane. The packet
buffers use six more of the same macro.
The Tiny Tapeout SRAM example gives the macro size as 236.8 x 118.78 um. Two
macros placed side by side fit in the 8x4 allocation and leave the rest of the
tile for logic and routing. The host can write both at once or give each lane
its own program. Host reads work while `HOST_RUN` is low.

Each macro is single-port and synchronous. Lane fetch presents the next PC,
and the registered macro output is the instruction for the PC that becomes
current on that edge. `HOST_RUN` must stay low during load and readback.
After reset or power-down, SRAM contents are undefined until the host writes
them. There is no flip-flop shadow of the instruction store.

The integration follows Tiny Tapeout `ttihp-cmos5l-sram-example`:
`Project.ExtendPowerStripes`, the example PDN pitch, `A_DLY` tied high, and
BIST ports tied off. LibreLane loads `librelane_plugin_sram_pdn.py` because
`tt-gds-action@ttihp27a` runs `tt_tool.py --harden` from the repository root.

The `209f9a1` harden routed with 0 detailed-routing DRC errors, then
`OpenROAD.IRDropReport` stopped with PSM-0069. The shorts sit on the SRAM
Metal4 obstruction band between `VDD!` and `VDDARRAY!` (die y 77.355 to
83.475 with the macros flipped at y 3.78). The GDS has no Metal4 in that
band. LibreLane 3.1.0's power-grid check treats the LEF obstruction as metal.
`Project.SramPsmView` cuts that obstruction to the GDS Metal4 for the IR-drop
step only, and `Project.SramPsmRestore` puts the PDK masters back afterward.
Power-pin rectangles are not moved.

After that step the IR-drop report says every shape on VPWR and VGND is connected, and
Netgen LVS reports that the circuits match uniquely. The hardened numbers are in
[verification.md](verification.md).

## Area and what limits the design

The harden uses 440,805 um^2 of cells and macros, 37.9 % of the placed area. The eight SRAM
macros are 225,017 um^2 of that. Area was never the limit:

- **Clock.** The slowest path runs from a program SRAM output through one lane's decode and
  execute logic. More logic would not shorten it.
- **Pins.** There are eight bidirectional pins, and two lanes use all of them. A third lane
  would have none.
- **Memory.** A flip-flop instruction store did not route, so more program space would mean
  more macros, not more cells.
- **Host link.** A burst takes 8 SCK cycles per byte. That is 64 core clocks at the 4-clock
  floor and 80 at the recommended 5.

The first version of the chip used about a fifth of its area. Six more macros, the
[packet buffers](#packet-buffers), went into the free space because they had the clearest
measured use: a lane could already send 10BASE-T at the full 10 Mbps, but the host could not
feed it. A faster host link alone would have meant SCK phases below the 4-clock floor. More
lanes would have had no pins, and deeper register FIFOs would have cost far more area per byte.

## Pmod requirements

The ASIC pins are digital 3.3 V on the demo board.

- UART/SPI: direct 3.3 V wiring is enough for a same-voltage peer.
- I2C: external pull-ups are required.
- USB low speed and 10BASE-T: external transceiver, magnetics or USB
  single-ended conversion, and 3.3 V level shifting stay on the Pmod.
  `hardware/pmod/README.md` has the net tables and parts list.
- 10BASE-T also needs a clock within ±100 ppm. The measured RP2350 demo-board
  clock was about +92 ppm and will vary by board; use a dedicated oscillator if
  the board clock is outside the Ethernet budget.
