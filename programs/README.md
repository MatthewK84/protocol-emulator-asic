# Example programs

These are protocol programs for the Dual-Engine Pin CPU v2. The protocol lives
in the instruction stream; the silicon only supplies pin, timing, FIFO, CRC,
and trigger primitives.

| File | Role |
| --- | --- |
| `uart_tx.s` / `uart_rx.s` | 8N1 UART on lane 0 |
| `spi_mode0.s` .. `spi_mode3.s` | SPI controller, all four modes |
| `i2c_write.s` | Open-drain I2C write (100 kHz class delays) |
| `i2c_400k_note.s` | Same controller with shorter delays for 400 kHz |
| `crc_frame.s` | Host-configured CRC over one byte |
| `cross_trigger.s` | Lane 0 sets trigger 0; lane 1 waits and timestamps |
| `wire_frame.s` | Dual-lane binary wire-format TX/RX with SFD lock, CRC-8, and timestamps |
| `wire_frame_tx.s` | Lane 0 wire-format transmitter used by `wire_frame.s` |

Assemble with:

```sh
cd toolchain
cargo run -- assemble ../programs/uart_tx.s -o ../programs/uart_tx.hex
```

## Stretch protocol notes

These are firmware extensions, not new silicon blocks.

- **JTAG/SWD**: map TCK/SWCLK, TMS/SWDIO, TDI, TDO onto lane pins. Use `OUT`/`IN` plus `DELAY` for TCK. SWD turnaround is `OE` on the data pin.
- **PS/2**: clock and data are open-drain. Inhibit by driving clock low (`OE=1`). Sample data on the falling clock with `WAIT fall`.
- **Low-speed USB (1.5 Mbps)**: use `SYNC` NRZI, bit-stuff, and edge modes plus `CRC_STEP` with a CRC-5 or CRC-16 setup. A Pmod must provide the USB transceiver / D+/D- single-ended conversion and 3.3 V levels. The on-chip engines do not include analog USB PHYs.
- **10BASE-T (10 Mbps)**: Manchester assist (`SYNC man`) and CRC-32 setup are the architectural hooks. A Pmod must provide the differential transceiver, magnetics, and 3.3 V translation. If the RP2350 clock (+92 ppm on the measured board) is outside the ±100 ppm 10BASE-T budget, drive `clk` from a dedicated ≤100 ppm oscillator.

I2C requires external pull-ups on the Pmod. The ASIC pins are push-pull capable; open-drain is created by driving 0 and releasing with `OE`.
