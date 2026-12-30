[![Dual-Engine Pin CPU: the finished layout with its metal layers pulled apart](docs/images/hero-banner.png)](https://matthewk84.github.io/protocol-emulator-asic/viewer/?view=layers)

[![gds](https://github.com/MatthewK84/protocol-emulator-asic/actions/workflows/gds.yaml/badge.svg?branch=main)](https://github.com/MatthewK84/protocol-emulator-asic/actions/workflows/gds.yaml)
[![test](https://github.com/MatthewK84/protocol-emulator-asic/actions/workflows/test.yaml/badge.svg?branch=main)](https://github.com/MatthewK84/protocol-emulator-asic/actions/workflows/test.yaml)
[![hardcaml](https://github.com/MatthewK84/protocol-emulator-asic/actions/workflows/hardcaml.yaml/badge.svg?branch=main)](https://github.com/MatthewK84/protocol-emulator-asic/actions/workflows/hardcaml.yaml)
[![fuzz](https://github.com/MatthewK84/protocol-emulator-asic/actions/workflows/fuzz.yaml/badge.svg?branch=main)](https://github.com/MatthewK84/protocol-emulator-asic/actions/workflows/fuzz.yaml)

**[See it work](https://matthewk84.github.io/protocol-emulator-asic/)** · [3D viewer](https://matthewk84.github.io/protocol-emulator-asic/viewer/) · [Datasheet](https://matthewk84.github.io/protocol-emulator-asic/datasheet/) · [Architecture and ISA](docs/architecture.md) · [Verification](docs/verification.md) · [Example programs](programs/README.md)

# Dual-Engine Pin CPU

This chip emulates serial protocols in software. It has two small processors, called
lanes. Each one drives four pins, runs one 16-bit instruction per clock, and keeps its
timing exact to the clock. To support another protocol, you load another program.

**Judges: start here.**

1. [The write-up](docs/writeup.md): the idea, the results, and what is missing.
2. [The website](https://matthewk84.github.io/protocol-emulator-asic/): play the recordings and
   watch the chip stop a bad order.
3. [Run it in five minutes](docs/writeup.md#run-it-in-five-minutes).

It is an entry for the
[Jane Street Protocol Emulator ASIC Competition](https://tinytapeout.com/competitions/jane-street-tt-protocol-emulator/),
built for Tiny Tapeout shuttle `ttihp27a` on IHP's 130 nm CMOS5L process. It takes 8x4 tiles
and runs at 60 MHz.

## The layout

![Annotated floorplan: every placed cell colored by design block, with the area of each block](docs/images/die-floorplan-annotated.png)

This is the finished layout, not a sketch. Each colored mark is one real cell at its real
position. The tools flatten the design, so a cell is colored by the registers it feeds.

### See it in 3D

[The 3D viewer](https://matthewk84.github.io/protocol-emulator-asic/viewer/) runs in the
browser with nothing to install. Turn the chip, hide blocks or layers, pull the metal layers
apart, or point at a cell to name it. It also links to the Tiny Tapeout viewer, which loads
every polygon. On a phone or tablet that link opens a simplified copy, without fill cells
and memory insides, because the full chip needs more memory than a phone browser allows.

| [Blocks](https://matthewk84.github.io/protocol-emulator-asic/viewer/?view=blocks) | [Layers](https://matthewk84.github.io/protocol-emulator-asic/viewer/?view=layers) | [Close-up](https://matthewk84.github.io/protocol-emulator-asic/viewer/?view=closeup) |
| --- | --- | --- |
| [![3D view of the design blocks on the die](docs/images/viewer-blocks.png)](https://matthewk84.github.io/protocol-emulator-asic/viewer/?view=blocks) | [![3D view of the six drawn layers, pulled apart](docs/images/viewer-layers.png)](https://matthewk84.github.io/protocol-emulator-asic/viewer/?view=layers) | [![3D view of real wires and transistors in a small window](docs/images/viewer-closeup.png)](https://matthewk84.github.io/protocol-emulator-asic/viewer/?view=closeup) |
| Where each part of the design landed | Transistors at the bottom, four metal layers above | The real shapes in a 36 x 24 µm window |

## How it works

![Architecture: a host loader feeds two identical lanes that share a trigger bus](docs/images/architecture-block-diagram.png)

A host loads a program into each lane over SPI and then lets the lanes run. Each lane has its
own 256-word memory, so neither ever waits for the other. The hardware helps with the parts
that are slow in software: CRC, line coding, timeouts and timestamps. Two packet buffers, one
for each direction, hold a whole Ethernet frame, so the host does not have to keep up with
the wire.

![Instruction set: 20 instructions and the bits each one uses](docs/images/isa-encoding-map.png)

## What it can run

| Protocol | Rate at 60 MHz | Notes |
| --- | --- | --- |
| UART | set by the program | Send, receive and loopback, 8N1 |
| SPI | set by the program | Controller, modes 0 to 3 |
| I2C | set by the program | Write, with open-drain pins |
| USB | 1.5 Mbps | Low speed, packets both ways, needs an outside transceiver |
| JTAG | 1.71 MHz | Probe on one lane, target on the other |
| Ethernet | 10 Mbps | Sends and receives whole frames up to 1,514 bytes, needs outside parts |
| I2C registers | 400 kHz | Writes, reads, repeated START, clock stretching |
| SPI target | up to 2 MHz | Answers like a flash memory |
| SWD | about 2 MHz | Debug probe |
| CAN 2.0A | 500 kbit/s | Sends and receives, gives way on arbitration, needs an outside transceiver |
| 1-Wire | standard speed | Controller |
| PS/2 | 12.5 kHz | Keyboard |
| WS2812 | 800 kbit/s | LED strip |
| MDIO * | 2.5 MHz | Controls an Ethernet PHY, clauses 22 and 45 |
| ST7735 * | 15 MHz | Color display |
| T55xx and EM4305 * | 125 kHz field | Writes RFID tags and makes the radio wave itself, needs a coil driver |
| USB Power Delivery * | 300 kbit/s | Sends only, needs an outside line driver |

\* Not our choice: a [public random number](docs/random-draw.md) picked these five from a list of
35, after the chip was finished. All five worked without changing it.

[sigrok](https://sigrok.org), a logic analyzer tool that we did not write, reads back all of
them except Ethernet, for which it has no decoder. The I2C program has talked to a real part, the
audio codec on a Zybo Z7-20 board. The others have only met our own device models.
[Program notes](programs/README.md) lists what each one leaves out.

### It can check a message while it passes through

One lane forwards a trading order, and the other checks its quantity, price, and CRC at the
same time. A bad order is cut off before it counts. A good one is delayed by 8 clocks, 133 ns,
instead of its whole length. [How the frame guard works](docs/frame-guard.md)

## It runs on a real board

| Both wires in: all seven tests pass | Yellow wire out: test 1 fails | Green wire out: test 2 fails |
| --- | --- | --- |
| ![The board with both wires and a green light](docs/images/board-pass.jpg) | ![The board with the yellow wire removed and a red light](docs/images/board-no-yellow.jpg) | ![The board with the green wire removed and a red light](docs/images/board-no-green.jpg) |

The same source code, loaded into the FPGA on a Zybo Z7-20, runs at 60 MHz. On December 30, 2026
it passed its self-test 65,535 times in a row and exchanged data with the board's audio
codec, a part we did not make. We recorded the pins inside the FPGA: in the UART recording the
outputs match the simulation on all 32,768 clocks.
[Results, recordings, and what went wrong first](fpga/zybo-z7-20/results/README.md)

## Results

![Area and timing: 37.9 % of the placed area in use, positive slack in all three corners](docs/images/silicon-metrics-area-timing.png)

![Framing latency: the same clock count on every repeat](docs/images/framing-latency-timeline.png)

| Check | Result |
| --- | --- |
| Tiny Tapeout precheck | Passed, including the full KLayout DRC |
| Tests on the finished netlist | 73 of 73 pass |
| Formal properties | 10 of 10 proved for runs of any length; 18 of 18 planted bugs caught |
| Hardcaml model | Proved equivalent to the RTL, from each module up to the whole core |
| Rust and Hardcaml models | Match the RTL on every clock of all 39 programs and in random fuzzing |

The build also leaves warnings that do not block it: slew and load limits on SRAM pins, and
159 Magic overlaps from the SRAM abstract.
[Architecture](docs/architecture.md#slew-and-capacitance) explains each one. The numbers come
from commit `3576387`, gds run
[52185684388](https://github.com/MatthewK84/protocol-emulator-asic/actions/runs/52185684388),
and are kept in [docs/harden.json](docs/harden.json).

## Quick start

```sh
# Assemble and check an example
cd toolchain
cargo run -- assemble ../programs/uart_tx.s -o ../programs/uart_tx.hex
cargo run -- check ../programs/uart_tx.s
cargo test

# Simulate the RTL
cd ../test
make
```

![Pins and the six steps to load a program](docs/images/pinout-host-reload.png)

## Status

![Submission track: design, checks, and board run done, submission open](docs/images/roadmap-submission-track.png)

The [Zybo Z7-20 build](fpga/zybo-z7-20/README.md) has passed on the board. Two things have not been
run on hardware:

- the [RP2350 loader](host/README.md) for the demo board, tested against a simulated chip
- the [Pmod](hardware/pmod/README.md), which is net tables and a parts list

The submission is due **January 18, 2027, 11:59 pm AoE**.

## Documentation

| Read this | To learn |
| --- | --- |
| [Write-up](docs/writeup.md) | The whole project in ten minutes |
| [Datasheet](docs/info.md) | What the chip does and how to use it |
| [Architecture and ISA](docs/architecture.md) | How it is built, every instruction, the host commands |
| [Framing latency](docs/framing-latency.md) | The clock count of each pin path |
| [Verification](docs/verification.md) | What was checked, how, and where AI was used |
| [Frame guard](docs/frame-guard.md) | Checking an order while it passes through |
| [Wire format](docs/wire-format.md) | The example frame format |
| [Formal properties](formal/README.md) | What is proved about the RTL |
| [Power of Ten](docs/power-of-ten.md) | The coding rules and how they are enforced |

## Redrawing the pictures

The pictures and the viewer are drawn from a finished build, so they can be made again after
any change. Download the `GDS_logs` artifact of a gds run, then:

```sh
python3 scripts/extract_floorplan.py runs/wokwi/final   # needs klayout and Pillow
node scripts/generate_docs_graphics.cjs                 # needs Playwright and Pillow
```

## Contest links

[Competition page](https://tinytapeout.com/competitions/jane-street-tt-protocol-emulator/) ·
[Jane Street announcement](https://blog.janestreet.com/protocol-emulator-asic-competition/) ·
[Shuttle ttihp27a](https://app.tinytapeout.com/shuttles/ttihp27a)
