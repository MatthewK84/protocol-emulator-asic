# Dual-Engine Pin CPU: the write-up

An entry for the Jane Street Protocol Emulator ASIC Competition, by Matthew Kolakowski.
The [website](https://matthewk84.github.io/protocol-emulator-asic/) shows the same results with
real recordings that you can play.

## In short

- **What it is.** A chip with two small processors that drive eight pins. A protocol is a
  program. To support another one, you load another program.
- **What it runs.** UART, SPI on both sides, I2C, USB low speed, JTAG, SWD, CAN, 1-Wire,
  PS/2, WS2812, and 10 Mbps Ethernet. The silicon did not change for any of them.
- **What is new.** It checks a trading order while the order passes through, and stops a bad
  one before it counts. The delay is 8 clocks, 133 ns, for every edge.
- **What has run on hardware.** The same source code passes its self-test on an FPGA board at 60 MHz
  and talks to a real audio codec over I2C. The chip itself has not been made.

## The idea

A normal microcontroller can imitate a protocol, but its timing depends on caches, interrupts,
and shared buses. A fixed UART or SPI block has exact timing, but it can do only that. We
wanted both: the exact timing of hardware and the freedom of a program.

So the chip promises one thing: **an instruction takes the same number of clocks every time.**
If you can count the instructions in a loop, you know when the pin moves. Everything else in
the design follows from that promise.

## The design

Each processor, called a lane, runs one 16-bit instruction per clock at 60 MHz and owns four
pins. It has its own memory for 256 instructions. A host, such as the RP2350 on the demo
board, loads the programs over SPI.

We had to choose in five places.

**Two lanes, not one or four.** Two lanes can be the two ends of a link, or a sender and a
receiver, or a forwarder and a checker. That last pair is what a trading system needs. Four
lanes would have had two pins each, too few for SPI or JTAG.

**A memory for each lane.** With one shared memory, one lane would sometimes wait for the other,
and the timing promise would be gone.

**Help with bits, not with protocols.** There is no CAN block or USB block. There are small
helpers that many protocols share: a CRC with any polynomial up to 32 bits, bit stuffing,
NRZI and Manchester decoding, timeouts, and time stamps. CAN, USB, and Ethernet all use the
same CRC hardware with other settings.

**Every wait has a limit.** A lane that waits for a pin also starts a counter. If nothing
happens, it goes on and can see that it timed out. A program cannot hang, and this is proved.

**Large buffers instead of more logic.** The first version used only a fifth of its area. More
lanes would have had no pins, and a faster clock was limited by the memories. The real problem
was that the host could not deliver Ethernet data fast enough. So the free space became two
packet buffers that hold a whole frame each.

## What it can run

| Protocol | Speed | Instructions |
| --- | ---: | ---: |
| WS2812 LED strip | 800 kbit/s | 15 |
| SPI target, as a flash memory | up to 2 MHz | 55 |
| 1-Wire controller | standard | 69 |
| I2C controller | 400 kHz | 89 |
| PS/2 keyboard | 12.5 kHz | 104 |
| SWD debug probe | about 2 MHz | 108 |
| CAN 2.0A, send and receive | 500 kbit/s | 92 + 84 |

UART, SPI controller, USB low speed, JTAG, and Ethernet are older programs in the same
folder. [programs/README.md](../programs/README.md) says what each one leaves out.

These are more than demos of the easy half. The I2C program lets the other side stretch the
clock. The CAN program stops sending when it loses arbitration, which it must notice within
one bit. The PS/2 keyboard gives way when the PC wants to talk.

### Five protocols that we did not choose

If the author chooses the protocols, the author chooses the easy ones. So a public random
number picked five from a list of 35. We published the list, the rules, and the script before
the number existed. It drew these:

| Drawn | Speed | Instructions |
| --- | ---: | ---: |
| T55xx RFID tag writer | 125 kHz field | 44 |
| MDIO, Ethernet PHY control | 2.5 MHz | 66 |
| ST7735 color display | 15 MHz | 28 |
| EM4305 RFID tag writer | 125 kHz field | 48 |
| USB Power Delivery transmitter | 300 kbit/s | 146 |

All five work in simulation at their real speed, and the chip did not change. For the RFID tags it
makes the radio wave itself and writes data by pausing it. USB Power Delivery needs an edge
every 100 clocks while the code looks up symbols and computes a CRC. So lane 1 became a
metronome: it gives lane 0 a signal for each edge.

Three of them do only half a job. The tag writers do not read tags, and the USB program sends
but does not receive. [random-draw.md](random-draw.md) has the rules and all results.

## Checking an order while it leaves

A trading firm must check each order before it reaches the exchange: is the quantity too
large, is the price out of range? The simple way is to receive the order, check it, and send it
on. Every good order then arrives late by its own length.

The [frame guard](frame-guard.md) uses both lanes at once. Lane 0 copies the order to the output,
one bit behind. Lane 1 reads the same bits and compares each field with its limits as it
arrives. An order counts only if it ends with an end mark. If a limit is broken, lane 1 signals
lane 0 inside the chip, and the end mark is never sent.

| | Clocks | Time |
| --- | ---: | ---: |
| Check while it passes | 8 | 133 ns |
| Receive all of it first | 396 | 6.6 µs |

A bit lasts 6 clocks, and the chip has no compare instruction. So each bit of a limit became
one instruction. The value arrives lowest bit first. If the limit's bit is 1, the instruction is
`flag = flag AND data`; if it is 0, `flag = flag OR data`. After the last bit, the flag says
if the value is too high. To change a limit, the host rewrites those instructions.

If lane 1 stops for any reason, every order is blocked.

This works for our own order format. We also tried 10 Mbps Ethernet, and it does not fit: its
line code changes twice per bit, copying both halves takes 5 of the 6 clocks, and no time is
left to look at the signal from lane 1.

## Why we believe the tests

The same AI agent wrote most programs and most of the models that test them. A shared
misunderstanding would pass every test. We used three things against that.

**A judge we did not write.** The tests record the chip's pins. sigrok, an open source logic
analyzer tool, then has to read back exactly what was sent. It does so for 19 programs. It
found a real mistake: our UART used 17 clocks per bit where the comment said
16. Our own test had accepted that.

**Planted mistakes.** Every check must also fail when it should. We change one line and see if
the check notices.

| What we break | What must notice | Caught |
| --- | --- | ---: |
| One line of the chip | The matching proof | 18 of 18 |
| One line of a protocol program | sigrok | 19 of 19 |
| The chip, but not its Hardcaml version | The equivalence proof | 5 of 5 |
| The FPGA build: cut wires, a missing part, no program | Its self-test | 4 of 4 |
| One output bit for one clock | The clock-by-clock comparison | 1 of 1 |

**Proofs that cover any length of run.** Ten properties hold for every input and forever, not
only for the first few clocks. For example, no byte in a buffer is lost or repeated. The chip is
also written a second time in Hardcaml, and all 12 modules are proved to behave the same as
the Verilog.

Three models, in Verilog, Hardcaml, and Rust, run every program and must agree on every clock.
Over 39 programs and 2,653,288 clocks they never differed. A fuzzer repeats this with new
random programs every night.

[verification.md](verification.md) lists every check, the command that runs it, and what it does not
cover.

## On a real board

![The board with both wires fitted: the large light is green](images/board-pass.jpg)

We loaded the same source code into the FPGA on a Zybo Z7-20 board. Only the memories are replaced,
because an FPGA has its own. Seven programs run at 60 MHz, send data through real pins and two
jumper wires, and check what comes back.

| Check | Result |
| --- | --- |
| Both wires in | All seven tests pass |
| First wire out | Test 1, UART, fails, as it must |
| Second wire out | Test 2, SPI, fails, as it must |
| Repeat until the counter is full | 65,535 passes, no failure |

The seventh test is the most useful one, because we did not make the part on the other end. The
I2C program resets the board's audio codec and reads a volume register. The answer is `0x097`, the
value in the maker's data sheet. It then writes `0x01F` and reads that back.

We also recorded the pins inside the FPGA and compared them with the simulation. For the UART test,
the outputs are the same on all 32,768 clocks. For the codec, they make the same 362 changes in
the same order. Each clock pulse is one clock longer on the board, because the I2C program waits
until the wire has really risen.

An FPGA shows that the design works through real pins. It says nothing about the finished chip's
speed, power, or memories. The [results page](../fpga/zybo-z7-20/results/README.md) has the
recordings, the commands that check them, and what went wrong first.

## The silicon

| | |
| --- | --- |
| Process and size | IHP 130 nm CMOS5L, 8 x 4 Tiny Tapeout tiles |
| Clock | 60 MHz, with 2.7 of 16.7 ns to spare in the slowest corner |
| Area in use | 37.9 %; half of that is memory |
| Precheck | Passed |
| Tests on the finished netlist | 73 of 73 |

Two results took the most work.

**From 33 to 60 MHz.** The first version read its program memory on the other clock edge, so the
longest path had only half a clock. The next address now goes straight to the memory. No
instruction changed its number of clocks.

**Wires to the memories.** The upper two memories first had their pins on the far side, so their
outputs crossed the whole block and 11 of them were overloaded. Turning the memories over
fixed ten of the eleven.

What remains: 26 memory input pins switch more slowly than their limit in the slowest corner,
and one output is 3 % over its load limit. The timing still passes with those delays included.

## What we learned

- **Short proofs mislead.** One proof covered only the first few clocks and passed. The fuzzer then
  found the difference it had missed. We replaced every short proof with an unlimited one.
- **A test can be too kind.** The UART test read the slow byte correctly, as a real receiver would.
  Now a test also checks the time of every edge.
- **The last clocks decide.** The hard part of most programs was not the protocol, but fitting a
  check or a branch into a bit without moving an edge.

## What is not done

1. **The chip itself has not been made.** Seven of the programs have run on an FPGA board. The rest,
   the frame guard among them, have only run in simulation.
2. **One real device so far.** Only the I2C program has talked to a part we did not make. The other
   device models are ours.
3. **The frame guard uses our own format** and needs its two input pins joined outside the chip.
4. **Some protocols need outside parts.** CAN and USB need a transceiver, and Ethernet a
   transformer. The [adapter board](../hardware/pmod/README.md) is a design on paper.

## Run it in five minutes

You need Python 3.11 or newer, Icarus Verilog, and sigrok-cli.

```sh
git clone https://github.com/MatthewK84/protocol-emulator-asic
cd protocol-emulator-asic
pip install -r test/requirements.txt
(cd test && make COCOTB_TEST_MODULES=test_library,test_frame_guard)
python3 scripts/sigrok_check.py --recorded
```

The last command prints one line for each protocol: whether sigrok read it back, and whether it
refused the copy with a planted mistake. `cd test && make` runs everything, with the two
RFID programs too, and takes longer.

## Who did what

**AI.** AI coding agents produced most of the code, tests, and documents. They also supplied
many of the ideas, among them the packet buffers, the frame guard, the public random draw,
sigrok as the judge, and the planted mistakes.

**The author.** Matthew Kolakowski set the goals and chose the two-lane design, the first set of
protocols, and the coding rules. They reviewed every line of code, approved the plans, and
decided what was merged.

[verification.md](verification.md#ai-tool-use) has the details.
