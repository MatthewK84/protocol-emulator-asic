# Dual-Engine Pin CPU

Reprogrammable protocol emulator for the
[Jane Street Protocol Emulator ASIC Competition](https://tinytapeout.com/competitions/jane-street-tt-protocol-emulator/)
on Tiny Tapeout IHP 130 nm CMOS5L, shuttle `ttihp27a`, 8x4 tiles.

Deadline: **18 January 2027, 11:59 pm AoE**.

Live documentation site: https://matthewk84.github.io/protocol-emulator-asic/

Interactive 3D GDS viewer: https://matthewk84.github.io/protocol-emulator-asic/viewer/

The protocol lives in software. The chip supplies two cycle-exact pin engines,
a shared 256x16 instruction memory, FIFOs, a cross-lane trigger bus, a
programmable CRC engine, and edge-sync helpers. UART, SPI, and I2C are example
programs, not fixed peripherals.

![Annotated floorplan of the hardened 8x4 die](docs/images/die-floorplan-annotated.png)

## Quickstart

```sh
# Assemble an example
cd toolchain
cargo run -- assemble ../programs/uart_tx.s -o ../programs/uart_tx.hex
cargo run -- check ../programs/uart_tx.s
cargo test

# RTL simulation
cd ../test
make
```

Host load sequence for the RP2350 demo board:

1. Reset the tile.
2. Read ID `0xD2C2`.
3. Write the 256 instruction words.
4. Start the lanes and raise `HOST_RUN`.

After `ena=0` the tile loses state. Reload the program before running again.

![Tiny Tapeout pinout and RP2350 reload sequence](docs/images/pinout-host-reload.png)

## Status

All eighteen build issues (#1 to #18) are implemented. What is left is a run on real
hardware and the submission itself (#19).

| Item | Status |
| --- | --- |
| Clock | 60 MHz. `CLOCK_PERIOD` 16.66 ns, 0 setup and 0 hold violations in all three corners |
| Worst slack | Setup +2.19 ns (slow corner), hold +0.13 ns (fast corner) |
| GDS | LibreLane flow complete, 0 routing errors, LVS match |
| Tiny Tapeout precheck | Passed, including the full KLayout DRC |
| Gate-level simulation | `TESTS=33 PASS=33 FAIL=0 SKIP=0` on the hardened netlist |
| Active area | 243,244 um^2 (20.3 % of the placed area) |
| Cut-through framing | Zero cycles of jitter; SOF to EOF 44 clocks, 733 ns |
| Formal | 9 of 9 property sets proved by unbounded induction; 12 of 12 deliberate RTL bugs caught |
| Hardcaml and Rust models | Match the RTL on every clock of all 24 programs and in constrained-random fuzzing. Hardcaml is also proved equivalent, from each module up to the whole core, for runs of any length |
| Protocols | UART, SPI modes 0-3, I2C, low-speed USB, JTAG, Ethernet (10 Mbps receive, 1.5 Mbps transmit) |
| FPGA | Zybo Z7-20 build with a self-checking loopback. **Not run** in Vivado or on the board |
| Demo board | RP2350 loader, tested against the simulated chip. **Not run** on a board |
| Pmod | Net tables and parts list. **Not built** |

The harden finished with warnings that do not block it: slew and capacitance limits on
SRAM macro pins, 46 Magic overlaps from the SRAM abstract, and unset `VSRC_LOC_FILES` /
`PNR_SDC_FILE` / `SIGNOFF_SDC_FILE`. [Architecture](docs/architecture.md#slew-and-capacitance)
explains each one. Numbers come from commit `9edcf0b`, run
[52123513527](https://github.com/MatthewK84/protocol-emulator-asic/actions/runs/52123513527), and
are in [docs/harden.json](docs/harden.json).

![Post-fill area and LibreLane tool frequency estimates](docs/images/silicon-metrics-area-timing.png)

![Cut-through framing latency timeline](docs/images/framing-latency-timeline.png)

## Documentation

- [Datasheet site](https://matthewk84.github.io/protocol-emulator-asic/)
- [3D GDS viewer](https://matthewk84.github.io/protocol-emulator-asic/viewer/)
- [Datasheet](docs/info.md)
- [Architecture and ISA](docs/architecture.md)
- [Framing latency](docs/framing-latency.md)
- [Power of Ten matrix](docs/power-of-ten.md)
- [Verification](docs/verification.md)
- [Program notes](programs/README.md)
- [Zybo Z7-20 build](fpga/zybo-z7-20/README.md)
- [RP2350 loader](host/README.md)
- [External Pmod](hardware/pmod/README.md)
- [Wire format](docs/wire-format.md)
- [Formal properties](formal/README.md)

![Architecture block diagram](docs/images/architecture-block-diagram.png)

![16-bit ISA encoding map](docs/images/isa-encoding-map.png)

![Submission roadmap](docs/images/roadmap-submission-track.png)

## Contest links

- Competition page: https://tinytapeout.com/competitions/jane-street-tt-protocol-emulator/
- Jane Street announcement: https://blog.janestreet.com/protocol-emulator-asic-competition/
- Shuttle: https://app.tinytapeout.com/shuttles/ttihp27a
