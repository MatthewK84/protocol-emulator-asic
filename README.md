# Dual-Engine Pin CPU

Reprogrammable protocol emulator for the
[Jane Street Protocol Emulator ASIC Competition](https://tinytapeout.com/competitions/jane-street-tt-protocol-emulator/)
on Tiny Tapeout IHP 130 nm CMOS5L, shuttle `ttihp27a`, 8x4 tiles.

Deadline: **18 January 2027, 11:59 pm AoE**.

The protocol lives in software. The chip supplies two cycle-exact pin engines,
a shared 256x16 instruction memory, FIFOs, a cross-lane trigger bus, a
programmable CRC engine, and edge-sync helpers. UART, SPI, and I2C are example
programs, not fixed peripherals.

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

## Status

Hardened commit `075cc91` on Tiny Tapeout IHP CMOS5L. Live GDS viewer:
https://matthewk84.github.io/protocol-emulator-asic/

| Item | Status |
| --- | --- |
| RTL, ISA, host loader | Implemented |
| Rust assembler / checker / simulator | Implemented, zero dependencies |
| Example programs | UART, SPI modes 0-3, I2C, CRC, cross-lane trigger |
| cocotb RTL tests | See `docs/verification.md` |
| Formal FIFO and watchdog BMC | Passed locally |
| `CLOCK_PERIOD` | 30 ns (`info.yaml` `clock_hz` 33333333). Slow-corner setup slack +2.132 ns |
| GDS / LibreLane | `075cc91` flow complete, 0 DRT errors, 0 setup violations, 0 hold violations, LVS unique match |
| Tiny Tapeout precheck | Full IHP-SG13CMOS5L KLayout DRC passed |
| Gate-level simulation | `TESTS=11 PASS=11 FAIL=0 SKIP=0` |
| FPGA / Vivado | Plan only, no fabricated numbers |
| RP2350 hardware bench | Not run |
| Hardcaml equivalence model | Not run |

The harden finished with non-blocking warnings, including MaxSlew, MaxCap,
unset `VSRC_LOC_FILES`, and 44 Magic illegal-overlap warnings. Those warnings
are listed in `docs/verification.md`. LibreLane still printed `Flow complete.`

## Documentation

- [Datasheet](docs/info.md)
- [Architecture and ISA](docs/architecture.md)
- [Power of Ten matrix](docs/power-of-ten.md)
- [Verification](docs/verification.md)
- [Program notes](programs/README.md)
- [Zybo Z7-20 plan](fpga/zybo-z7-20/README.md)
- [GDS viewer](https://matthewk84.github.io/protocol-emulator-asic/)

## Contest links

- Competition page: https://tinytapeout.com/competitions/jane-street-tt-protocol-emulator/
- Jane Street announcement: https://blog.janestreet.com/protocol-emulator-asic-competition/
- Shuttle: https://app.tinytapeout.com/shuttles/ttihp27a
