# Formal checks

Nine SymbiYosys jobs prove properties of the RTL in `src/`. Every job runs in
`mode prove`: a base case plus k-induction, so a PASS holds for all time and not
for a bounded number of clocks. `run_formal.py` checks for that and fails a job
that only reaches a bounded result.

```sh
python3 formal/run_formal.py                 # all proofs, then the mutants
python3 formal/run_formal.py --job lane      # one job
cd formal && sby -f lane.sby                 # raw SymbiYosys
```

You need `sby`, `yosys`, and `z3` on `PATH`. CI uses the OSS CAD Suite.

| Job | Depth | What is proved |
| --- | --- | --- |
| `fifo` | 2 | Agrees with a shift-register queue: no overflow, underflow, loss, duplication, or reordering |
| `watchdog` | 2 | Expires after exactly the loaded number of ticks (0 means 65536), and never before a load |
| `crc` | 2 | Matches a long-division reference, and reflected mirrors unreflected, for every width 1..32, polynomial, initial value, and bit stream |
| `edge_sync` | 2 | NRZI, stuffing, and Manchester state moves only on a strobe and matches a plain record of the last seven bits |
| `leaf` | 3 | ALU shifts and sums, illegal-opcode decode, register file as memory, trigger set/clear, two-flop synchronizer |
| `lane` | 3 | Every stall is armed, counts down, and exits, so 65536 waiting cycles is a hard bound; the prefetch address is always the next PC; a halted or paused lane has no side effects; an illegal word always faults and halts |
| `host_loader` | 3 | Bytes match an independent SPI receiver; at most one strobe fires, and only for a complete legal command or a burst byte; TX never overflows, RX never underflows; a burst removes exactly the byte it sends; faults are sticky |
| `pktbuf` | 3 | Every byte that goes in comes out once, unchanged and in its turn, at any fill level up to 1,537 bytes; nothing leaves before the start level or the end of the burst; a waiting byte is never stuck |
| `latmon` | 3 | Minimum, last, and maximum stay ordered; jitter is set only when they differ |
| `top` | 4 | Whole chip with an abstract SRAM: `ena=0` zeroes every output at once, reset clears the pins on the next edge, and each lane always executes the word stored at its own PC |

The harnesses are in `props/`. They read DUT internals through Yosys `hierconn`
wires, so `src/` has no debug ports.

## Do the proofs mean anything?

`run_formal.py` also breaks eighteen lines of RTL, one at a time, and requires the
matching proof to fail. A proof that survives fails the run.

## Limits

- The `lane` proof fixes the CRC configuration at the reset default. The `crc`
  job covers every configuration.
- The `top` proof tracks one arbitrary SRAM address exactly and leaves all other
  reads unconstrained. That covers all 256 words, but not SRAM timing.
- Two-state proofs do not cover metastability, X propagation, or gate timing.
- These jobs do not prove that a protocol program is correct. cocotb,
  co-simulation, and the fuzzer cover behavior.

Equivalence between `src/` and Hardcaml is separate: see `equiv/README.md`.
