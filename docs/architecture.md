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

```
                 ui_in / host SPI
                        |
                   host_loader
                        |
              +---------+---------+
              |   pe_imem 256x16  |
              +----+---------+----+
                   |         |
               pe_lane0   pe_lane1
               uio[3:0]   uio[7:4]
                   |         |
                   +----+----+
                        |
                     pe_trig
                        |
                     uo_out status
```

Each lane contains a register file, ALU, watchdog, CRC engine, edge-sync helper,
and TX/RX FIFOs of depth 4.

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
| 0x06 | DELAY | `[7:0]` count, or `[9:8]` = 1 for X, 2 for `{Y,X}`; `[10]` enables side-set |
| 0x07 | LDI | `[10:8]` register, `[7:0]` immediate |
| 0x08 | MOV | `[10:8]` dest, `[7:5]` source |
| 0x09 | ALU | `[10:8]` op, `[7:5]` register, `[4:0]` immediate |
| 0x0A | JMP | `[10:8]` condition, `[7:0]` address |
| 0x0B | DJNZ | `[10:8]` register, `[7:0]` address |
| 0x0C | FIFO | `[10]` 0=PUSH ISR to RX, 1=PULL TX to OSR |
| 0x0D | TRIG | `[10]` 0=set/clear, 1=wait; `[9:8]` id; `[7]` clear |
| 0x0E | CRC | `[10:9]` init / step ACC / step pin / read |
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
| 0x06 | TX_PUSH | lane, byte |
| 0x07 | RX_POP | lane, then one data byte |
| 0x08 | START | lane mask |
| 0x09 | HALT | lane mask |
| 0x0A | ENG_RST | none; resets both lanes, keeps IMEM, FIFOs, CRC and edge settings, and trigger lines |
| 0x0C | WR_CRC | lane, field, 4 data bytes |
| 0x0D | WR_EDGE | lane, config byte |
| 0x0E | RD_FAULT | returns fault sticky bits |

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

## Clock

The demo board can supply 60 MHz. The hardened constraint is slower.

The worst post-route path is a half cycle: SRAM `A_DOUT` rises, the next-PC
logic runs, and a falling-edge address register captures the result.

| Harden | Period | Slow-corner setup slack | Worst arrival |
| --- | --- | --- | --- |
| `209f9a1` | 20 ns | -0.862 ns | 11.536 ns |
| `8b83fc0` | 25 ns | -0.368 ns | 13.527 ns |
| `075cc91` | 30 ns | +2.132 ns | 13.527 ns |

`CLOCK_PERIOD` is 30 ns, and `info.yaml` sets `clock_hz` to 33333333.
The `075cc91` baseline harden closed that constraint: 0 setup violations and 0 hold
violations on all three STA corners. Worst-corner setup slack on that baseline
was +2.132 ns on `nom_slow_1p08V_125C`. Worst-corner hold slack was +0.114 ns on
`nom_fast_1p32V_m40C`. LibreLane printed a possible-frequency estimate
of 72.6329 MHz on the slow corner for `075cc91`. The later `63b42d5` harden
again reported 0 setup and 0 hold violations. Its LibreLane possible-frequency
estimates were 75.7136 MHz slow, 121.0560 MHz typ, and 185.7374 MHz fast.
Those figures are tool estimates. The claimed hardened clock remains
33.333333 MHz.

## Instruction memory and SRAM plan

The flip-flop 256x16 memory did not route in the 8x4 tile. The instruction
memory is therefore two `RM_IHPSG13_1P_256x16_c2_bm_bist` macros, one per lane.
The Tiny Tapeout SRAM example gives the macro size as 236.8 x 118.78 um. Two
macros placed side by side fit in the 8x4 allocation and leave the rest of the
tile for logic and routing. Host writes are mirrored into both macros. Host
reads come from the lane-0 macro while `HOST_RUN` is low.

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
step only, and `Project.SramPsmRestore` puts the PDK masters back afterwards.
Power-pin rectangles are not moved.

On `8b83fc0`, that IR-drop report said all VPWR and VGND shapes were
connected. Worst-case drop was 0.123 mV on VPWR and 0.108 mV on VGND. Netgen
LVS reported that the circuits match uniquely. The harden then stopped
because slow-corner setup slack was -0.368 ns at 25 ns.

On `075cc91` at 30 ns, `Project.SramPsmView` again cut the SRAM Metal4
obstruction for the IR-drop step, and `Project.SramPsmRestore` put the PDK
masters back afterwards. The IR-drop report said all shapes on VPWR and VGND
were connected. VPWR average drop was `6.73e-06 V` and worst-case drop was
`1.03e-04 V`. VGND average drop was `6.16e-06 V` and worst-case drop was
`8.98e-05 V`. Netgen LVS reported `Circuits match uniquely.` and
`Check for LVS errors clear.` Detailed routing finished with 0 DRC errors.
The live documentation site is
https://matthewk84.github.io/protocol-emulator-asic/.
The 3D GDS viewer is
https://matthewk84.github.io/protocol-emulator-asic/viewer/.
The `075cc91` IR-drop numbers above are the baseline. The `63b42d5` IR-drop
report recorded VPWR average 6.12e-06 V, worst 8.84e-05 V, and VGND average
5.59e-06 V, worst 7.35e-05 V.

## Pmod requirements

The ASIC pins are digital 3.3 V on the demo board.

- UART/SPI: direct 3.3 V wiring is enough for a same-voltage peer.
- I2C: external pull-ups are required.
- USB low speed and 10BASE-T: external transceiver, magnetics or USB
  single-ended conversion, and 3.3 V level shifting stay on the Pmod.
- 10BASE-T also needs a clock within ±100 ppm. The measured RP2350 demo-board
  clock was about +92 ppm and will vary by board; use a dedicated oscillator if
  the board clock is outside the Ethernet budget.
