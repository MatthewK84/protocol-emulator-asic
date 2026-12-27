# Hardcaml vs Power-of-Ten formal equivalence

This suite proves that Verilog emitted from `hardcaml/`
matches the hand-written RTL in `src/`. Generated Verilog is never committed.
The runner always rebuilds it with `dune exec`.

```sh
eval $(opam env)
python3 formal/equiv/run_equiv.py
```

Yosys and ABC from the distro package are enough. A module that is not fully proved
fails the run. The whole suite takes about two minutes on four cores.

## Per-module status

Local runs with Yosys 0.33 and 0.52:

| Module | Method | Status | Notes |
| --- | --- | --- | --- |
| `pe_alu` | `equiv_simple` | PROVED combinational | |
| `pe_decode` | `equiv_simple` | PROVED combinational | |
| `pe_crc` | `equiv_induct` | PROVED k-induction | |
| `pe_trig` | `equiv_induct` | PROVED k-induction | |
| `pe_watchdog` | `equiv_induct` | PROVED k-induction | Hardcaml `count` debug port is stripped so the interface matches `src/` |
| `pe_fifo` | `equiv_induct` | PROVED k-induction | |
| `pe_pktbuf` | `scorr` + `pdr` | PROVED unbounded | Memory cut out; see below |
| `pe_edge_sync` | `equiv_induct` | PROVED k-induction | |
| `pe_regfile` | `equiv_induct` | PROVED k-induction | |
| `pe_lane` | `scorr` + `pdr` | PROVED unbounded | Debug outputs stripped on the Hardcaml side |
| `host_loader` | `scorr` + `pdr` | PROVED unbounded | |
| `pe_core` | `scorr` + `pdr` | PROVED unbounded | Memories cut out; see below |

The small modules use `equiv_make`, `equiv_simple`, and `equiv_induct`, which pair registers
by name. The larger ones do not work that way, because Hardcaml emits most registers
without a name.

## The large modules

`correspond.py` builds one circuit with both designs on the same inputs and asks ABC
whether any output can ever differ. `scorr` guesses which signals are equal by simulation
and keeps the guesses that hold by induction. `pdr` decides whatever is left. The answer
holds for runs of any length.

- **Power-up.** The proof starts with one clock of reset. A three-valued simulation first
  checks that this clock puts every register in a known state, whatever it held before.
- **Memories.** All eight 256 x 16 macros are cut out, one byte column at a time: two for
  the programs and six for the packet buffers. Both designs get the same arbitrary read
  data, and every write enable, write address, write data, read enable, and read address
  must match on every clock. Memories that start equal then stay equal. Columns pair up in
  name order, and a wrong pairing can only make the proof fail.

What this assumes about the memory: both sides start with the same contents and the same
output register, and the real macro behaves like `sram_stub.v`, which has the port list of
`RM_IHPSG13_1P_256x16_c2_bm_bist` and captures its inputs on the rising edge.

## Mutation tests

Each default run puts five bugs into temporary copies of `src/`, one at a time. Yosys or ABC
must produce a counterexample. A tool error or a timeout counts as missed.

| Bug | Proof that rejects it |
| --- | --- |
| `pe_alu.v`: AND becomes OR | `pe_alu` |
| `pe_lane.v`: `CFG` stores the wrong two bits of the jump pin | `pe_lane` |
| `host_loader.v`: a program write misses lane 1's copy | `host_loader` |
| `pe_imem.v`: host writes to the lane 1 macro use the lane's address | `pe_core` |
| `pe_pktbuf.v`: the write mask picks the wrong byte | `pe_pktbuf` |

A bug that needs tens of thousands of clocks to show, such as a counter that goes wrong near
its limit, can end in a timeout with no counterexample. The run still fails, since the
module is not proved.
