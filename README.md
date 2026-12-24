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

Hardened commit `63b42d5` on Tiny Tapeout IHP CMOS5L. Workflow run
[51652944603](https://github.com/MatthewK84/protocol-emulator-asic/actions/runs/51652944603)
merged PR #21 after PR #20.

| Item | Status |
| --- | --- |
| RTL, ISA, host loader | Implemented |
| Rust assembler / checker / simulator | Implemented, zero dependencies |
| Example programs | UART, SPI modes 0-3, I2C, CRC, cross-lane trigger, cut-through framing |
| Gate-level simulation | `TESTS=16 PASS=16 FAIL=0 SKIP=0` |
| Cut-through framing | 0 cycle jitter; TX SOF-EOF 44 cycles at 30 ns |
| `CLOCK_PERIOD` | 30 ns (`info.yaml` `clock_hz` 33333333). Claimed clock 33.333333 MHz |
| LibreLane slow-corner estimate | 75.7136 MHz tool estimate, not claimed clock |
| GDS / LibreLane | `63b42d5` flow complete, 0 DRT errors, 0 setup violations, 0 hold violations, LVS unique match |
| Tiny Tapeout precheck | Full IHP-SG13CMOS5L KLayout DRC passed |
| Active non-fill area | 248,455 um^2 (20.7% of 1,198,954 um^2 placed+filled) |
| FPGA / Vivado | Plan only, no fabricated numbers |
| RP2350 hardware bench | Not run |
| Hardcaml equivalence model | Not run |
| Yosys EQY | Not run |

The harden finished with non-blocking warnings, including MaxSlew (10, slow
corner), MaxCap (3, all corners), unset `VSRC_LOC_FILES` / `PNR_SDC_FILE` /
`SIGNOFF_SDC_FILE`, and 44 Magic illegal-overlap warnings. Those warnings
are listed in `docs/verification.md`. LibreLane still printed `Flow complete.`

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
- [Zybo Z7-20 plan](fpga/zybo-z7-20/README.md)

![Architecture block diagram](docs/images/architecture-block-diagram.png)

![16-bit ISA encoding map](docs/images/isa-encoding-map.png)

![Submission roadmap](docs/images/roadmap-submission-track.png)

## Contest links

- Competition page: https://tinytapeout.com/competitions/jane-street-tt-protocol-emulator/
- Jane Street announcement: https://blog.janestreet.com/protocol-emulator-asic-competition/
- Shuttle: https://app.tinytapeout.com/shuttles/ttihp27a
