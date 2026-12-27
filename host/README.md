# Loading programs from the RP2350 demo board

`pe_loader.py` loads an assembled `.hex` into the chip from the Tiny Tapeout demo board,
reads both lanes' memories back, and starts the lanes only if every word matches.

**Status:** tested against the RTL and on a desktop MicroPython interpreter. It has not run
on a demo board, because the chip does not exist yet.

## Use

```sh
mpremote fs cp host/pe_loader.py :/
mpremote fs cp programs/uart_tx.hex :/
```

```python
import pe_loader
chip = pe_loader.start("uart_tx.hex", lanes=1)   # 1 = lane 0, 2 = lane 1, 3 = both
chip.push(0, 0x41)                               # send one byte
chip.pop(1)                                      # next received byte, or -1
chip.fault()                                     # 0 if nothing went wrong
```

For whole frames, use the [packet buffers](../docs/architecture.md#packet-buffers). Stop the
lanes first, because `buffers` empties both:

```python
chip.load(words, lane=1)                         # a program for one lane only
chip.buffers(tx_lane=0, rx_lane=1, start_bytes=384)
chip.start(3)
chip.send(0, data)                               # one burst, any length up to 1,537
count, overflowed = chip.waiting()
chip.receive(1, count)
```

Python on the RP2350 is far too slow to feed a 10 Mbps frame while it is on the wire. Without
a faster host, set `start_bytes` to 2040: the frame then waits until its burst ends.

`start` prints the CRC-32 of the words read back. It raises `LoaderError`, and leaves the
lanes halted, if the chip ID or any word is wrong.

Programs that use the CRC unit also need `chip.write_crc(lane, poly, init, xor, flags)`
before they run. To do that, use `power_up`, `load` and `chip.start` separately. The
values are in [framing-latency.md](../docs/framing-latency.md).

## After a power-down

Selecting another project, removing power, or `ena=0` loses the program, the CRC setup,
and everything in the FIFOs. The instruction memory then holds arbitrary words, so never
start the lanes before a full load. Call `pe_loader.start()` again. It always does the same
steps:

1. Enable the tile and keep the RP2350's `uio` pins as inputs.
2. Set `ui_in` to its idle state: CS_N high, RUN low.
3. Start the clock, then hold reset for 1 ms. Reset is synchronous and does nothing
   without a clock.
4. Halt both lanes and check the chip ID.
5. Write all 256 words, zeros included, and read all of them back.
6. Issue ENG_RST, which empties the FIFOs, then START, then raise RUN.

## Clock

The default is 10 MHz. The protocol programs' bit rates assume 60 MHz, so pass
`clock_hz=60000000` for those. The RP2350 divides its own system clock to make this one,
and 60 MHz does not divide from its default 125 MHz. The nearest step up, 62.5 MHz, is above
what the chip is hardened for. Set the system clock to 120 MHz first, in the project's
section of `config.ini`:

```ini
[tt_um_matthewk84_dual_pin_cpu]
rp_clock_frequency = 120e6
clock_frequency = 60e6
```

Measure the clock before relying on a bit rate.

The loader waits five core clocks per SCK phase at clocks below 5 MHz. Above that, one
Python call already takes longer. A faster host (PIO or C) must keep that spacing.

## Two things to know

- **A full TX FIFO drops the byte.** Without a packet buffer it holds four, and the status byte has no full flag.
  Pace pushes to the program's bit rate and check `fault()`.
- **Instruction memory is readable only while RUN is low.** `verify` lowers it.

## Tests

```sh
micropython host/selftest.py                          # stub board, call order
make -C test COCOTB_TEST_MODULES=test_loader          # real protocol, against the RTL
```
