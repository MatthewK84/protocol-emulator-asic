# Formal checks

These SymbiYosys jobs prove local invariants on the bounded FIFO and watchdog.
They are BMC proofs, not a full-core proof.

```sh
cd formal
sby -f fifo.sby
sby -f watchdog.sby
```

Properties:
- FIFO `count` never exceeds depth 4, and empty/full match the count.
- Watchdog remaining count never exceeds 65536, and reset clears it.

A full dual-lane proof is intentionally out of scope for this PR because the
256x16 FF memory makes unbounded BMC expensive. The cocotb suite covers the
integrated host, UART, SPI, I2C, CRC, trigger, and watchdog paths.
