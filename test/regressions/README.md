# Regression programs

One minimized program per silicon bug found by review, formal, or the fuzzer.
`test/test_regressions.py` runs them at pin level on RTL and on the gate-level
netlist.

| Program | Bug it pins down |
| --- | --- |
| `fifo_back_to_back.s` | Consecutive `PULL` duplicated a byte and lost the next; `PUSH` into a just-filled FIFO vanished |
| `watchdog_twice.s` | Every second consecutive timeout expired immediately |
| `host_step.s` | `HOST_STEP` never executed an instruction |
| `crc_read_after_step.s` | `CRCREAD` directly after `CRCSTEP` returned the old CRC |
| `sync_nrzi_bits.s` | NRZI and stuffing helpers advanced per clock, not per bit |
| `sync_manchester_bits.s` | Manchester helper advanced per clock and returned the inverted half |

Cases saved by `scripts/fuzz.py` are a `.hex` image plus a `.stim` file with one
pin word per clock. `fuzz.py` replays them on all three models.

| Case | Bug it pins down |
| --- | --- |
| `fuzz_1_10` | Rust model: `SYNC MAJ` saw the majority flop one clock early |
| `fuzz_1_17` | Hardcaml: `RX_POP` with an illegal lane returned data and raised no fault |

Rebuild an image with
`cargo run --manifest-path toolchain/Cargo.toml -- assemble test/regressions/X.s -o test/regressions/X.hex`.
`cargo test` fails if a committed `.hex` differs from its source.
