# Five protocols picked by a public random number

The contest asks whether the chip can run protocols it was not designed for. If we pick
them, we pick the easy ones. So a public random number picks five. These rules, the pool,
and the script were pushed before the number existed.

## Rules

1. **The pool.** [random-draw-pool.txt](random-draw-pool.txt) holds 35 names. It is every
   decoder in sigrok (libsigrokdecode 0.5.3) that reads raw wires, without three groups:
   - protocols this repository already has, or had planned before the draw: `can`, `i2c`,
     `jtag`, `onewire_link`, `ps2`, `rgb_led_ws281x`, `spi`, `swd`, `uart`, `usb_signalling`
   - decoders that measure a signal and are not protocols: `counter`, `graycode`,
     `guess_bitrate`, `jitter`, `ook`, `parallel`, `pwm`, `seven_segment`, `signature`,
     `stepper_motor`, `timing`
   - buses that need more than the chip's 8 protocol pins: `gpib`, `ieee488`, `mcs48`, `z80`
2. **The draw.** [drand](https://drand.love) mainnet round **6771446**, due December 29,
   2026 at 20:00:00 UTC. `scripts/draw_protocols.py` sorts the pool by
   SHA-256 of `randomness:name` and takes the first five.
3. **The chip does not change.** No file in `src/` changes after commit `886e292`. Programs,
   CRC settings, device models, and tests may be added.
4. **sigrok is the judge.** The chip's pins are recorded from the Verilog simulation, and
   sigrok's own decoder must read back exactly what was sent. The same check must refuse a
   second recording made by a program with one deliberate mistake.
5. **Real speed.** Each protocol runs at its real bit rate. If a transfer takes too long to
   simulate at 60 MHz, the results say so and give the speed that was used.
6. **Everything is published** by January 8, 2027, including what fails and why.

## Result

Drawn December 29, 2026, at 20:01 UTC. drand round 6771446 gave
`0974dd57224dd1a10196cf460c469f0333890d9cb78ebb931f1348f32b14ee5d`, which picks the five below. `python3 scripts/draw_protocols.py` repeats the draw.

All five run at their real speed. sigrok reads back every one, and refuses every copy with a
planted mistake. No file in `src/` changed.

| Drawn | What it is | Speed | Instructions | sigrok read | Planted mistake |
| --- | --- | ---: | ---: | --- | --- |
| [`t55xx`](../programs/t55xx.s) | Writes RFID tags | 125 kHz field | 44 | One write to the settings block | A 1 lasts 40 field periods, not 56 |
| [`mdio`](../programs/mdio.s) | Controls Ethernet PHYs | 2.5 MHz | 66 | One write and three reads, clauses 22 and 45 | A write sends one byte less |
| [`st7735`](../programs/st7735.s) | Drives a color display | 15 MHz | 28 | Seven commands and six pixels | Commands are marked as data |
| [`em4305`](../programs/em4305.s) | Writes RFID tags of another maker | 125 kHz field | 48 | One write to the settings word | A 1 lasts 41 field periods, not 32 |
| [`usb_power_delivery`](../programs/usb_power_delivery.s) | Offers voltages to a USB-C device | 300 kbit/s | 146 | A charger's offer of four voltages, then "power ready" | The CRC is not computed |

Each program also talks to a device model written from the protocol's rules
(`test/library/models.py`).

### What they leave out

- **No real tag, PHY, display, or charger** has seen these signals. They are simulated.
- **The two RFID programs write and do not read.** sigrok's decoders cover the same half. A
  tag's answer needs an analog receiver in front of a pin.
- **USB Power Delivery only sends.** A real exchange needs an answer to every message, which
  another program would have to receive and check.
- **For `t55xx`, sigrok needed two settings.** It looks for pauses of more than 20 field
  periods. The current tag (ATA5577C) allows 8 to 20 and suggests 10, so we told sigrok to
  accept 8 or more.
- **The two RFID tests run on the Verilog only,** not on the finished netlist. One write takes
  up to two million clocks.

### What the draw taught us

- The RFID tags need a radio field. The chip makes the 125 kHz wave itself, one instruction per
  edge, and writes data by pausing it.
- USB Power Delivery needs an edge every 100 clocks while the code between edges changes all
  the time: it looks up codes, computes a CRC, and fetches bytes. So lane 1 became a
  metronome. It raises a trigger line every 100 clocks, and lane 0 waits for it before each
  edge. All edges land exactly on time.
