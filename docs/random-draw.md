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
`0974dd57224dd1a10196cf460c469f0333890d9cb78ebb931f1348f32b14ee5d`, which picks:

1. `t55xx`
2. `mdio`
3. `st7735`
4. `em4305`
5. `usb_power_delivery`

`python3 scripts/draw_protocols.py` repeats the draw.
