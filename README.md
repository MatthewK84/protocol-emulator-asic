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

| Item | Status |
| --- | --- |
| RTL, ISA, host loader | Implemented |
| Rust assembler / checker / simulator | Implemented, zero dependencies |
| Example programs | UART, SPI modes 0-3, I2C, CRC, cross-lane trigger |
| cocotb RTL tests | See `docs/verification.md` |
| Formal FIFO and watchdog BMC | Passed locally |
| `CLOCK_PERIOD` | 25 ns / 40 MHz. The 20 ns harden missed slow-corner setup by 0.862 ns |
| GDS, precheck, GLS | SRAM harden routed, then IR-drop failed on the LEF obstruction band. Precheck and GLS have not run |
| FPGA / Vivado | Plan only, no fabricated numbers |

## Documentation

- [Datasheet](docs/info.md)
- [Architecture and ISA](docs/architecture.md)
- [Power of Ten matrix](docs/power-of-ten.md)
- [Verification](docs/verification.md)
- [Program notes](programs/README.md)
- [Zybo Z7-20 plan](fpga/zybo-z7-20/README.md)

## Contest links

- Competition page: https://tinytapeout.com/competitions/jane-street-tt-protocol-emulator/
- Jane Street announcement: https://blog.janestreet.com/protocol-emulator-asic-competition/
- Shuttle: https://app.tinytapeout.com/shuttles/ttihp27a
