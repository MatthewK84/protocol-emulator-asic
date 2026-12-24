# Dual-Engine Pin CPU

## How it works

This design is a reprogrammable protocol emulator. There are no fixed UART, SPI,
or I2C peripherals. Two identical pin engines execute a 16-bit instruction
stream from a shared 256-word memory. Each engine can set pin values, set output
enables, sample pins, wait on levels or edges, delay for a bounded number of
cycles, shift bits, and exchange bytes with the host through small FIFOs.

Lane 0 owns `uio[3:0]`. Lane 1 owns `uio[7:4]`. A four-line trigger bus lets one
lane wake the other. A programmable CRC/LFSR and an edge-sync helper provide
hooks for framed and stretch protocols without hard-coding those protocols.

The RP2350 on the Tiny Tapeout demo board loads programs over a Mode-0 SPI-like
host port on `ui[2:0]` and `uo[0]`. After reset, or after the tile is deselected
and loses power, the host must reload instruction memory before starting a lane.

The hardened clock is 30 ns (33.333333 MHz). The `63b42d5` LibreLane run
closed setup and hold at that period. The `075cc91` baseline closed the same
constraint earlier. Documentation site:
https://matthewk84.github.io/protocol-emulator-asic/
3D GDS viewer:
https://matthewk84.github.io/protocol-emulator-asic/viewer/

![Clean die render of the hardened Dual-Engine Pin CPU v2](images/die-render-clean.png)

![Annotated floorplan with SRAM macros and logic cloud](images/die-floorplan-annotated.png)

## How to test

1. Hold `HOST_CS_N` high and pulse `rst_n` low.
2. Read the identity word `0xD2C2` with host opcode `0x01`.
3. Write the 256 instruction words with opcode `0x02`.
4. Pulse engine reset (`0x0A`), push any TX bytes (`0x06`), start the lanes
   (`0x08`), then drive `HOST_RUN` high.
5. Observe protocol pins on `uio[7:0]` and status on `uo[7:1]`.

The cocotb suite in `test/` performs this sequence for UART, SPI modes 0-3,
open-drain I2C, CRC, cross-lane triggers, watchdog timeout, reload after
`ena=0`, and the cut-through latency tests. Gate-level simulation of the
`63b42d5` netlist reported `TESTS=16 PASS=16 FAIL=0 SKIP=0`. The earlier
`075cc91` gate-level run reported `TESTS=11 PASS=11 FAIL=0 SKIP=0`.

![Pinout and host reload sequence](images/pinout-host-reload.png)

## External hardware

- I2C needs external pull-ups on the Pmod. Open-drain is created by driving 0
  and releasing the pin with `OE`.
- USB and 10BASE-T need an external transceiver, 3.3 V level handling, and, for
  10BASE-T, a clock source within ±100 ppm if the demo-board RP2350 clock is
  outside that budget.
- SPI, UART, and most GPIO protocols can be wired directly to a 3.3 V Pmod.
