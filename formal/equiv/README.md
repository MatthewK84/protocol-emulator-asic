# Hardcaml vs Power-of-Ten formal equivalence

This suite proves, or boundedly checks, that Verilog emitted from `hardcaml/`
matches the hand-written RTL in `src/`. Generated Verilog is never committed.
The runner always rebuilds it with `dune exec`.

```sh
eval $(opam env)
python3 formal/equiv/run_equiv.py
```

Yosys from the distro package is enough. The proof commands are
`equiv_make`, `equiv_simple`, `equiv_induct`, and, when induction does not
close, a `miter` plus `sat -verify` BMC with reset held for the first two
cycles and flops initialized to zero.

## Per-module status

Local run with Yosys 0.33:

| Module | Method | Status | Notes |
| --- | --- | --- | --- |
| `pe_alu` | `equiv_simple` | PROVED combinational | |
| `pe_decode` | `equiv_simple` | PROVED combinational | |
| `pe_crc` | `equiv_induct` | PROVED k-induction | |
| `pe_trig` | `equiv_induct` | PROVED k-induction | |
| `pe_watchdog` | `equiv_induct` | PROVED k-induction | Hardcaml `count` debug port is stripped so the interface matches `src/` |
| `pe_fifo` | `equiv_induct` | PROVED k-induction | |
| `pe_edge_sync` | `equiv_induct` | PROVED k-induction | |
| `pe_regfile` | `equiv_induct` | PROVED k-induction | |
| `pe_lane` | `miter` + `sat -seq 6` | BOUNDED depth 6 | `equiv_induct` did not close on the large lane state; BMC found no counterexample |
| `host_loader` | `miter` + `sat -seq 16` | BOUNDED depth 16 | `equiv_induct` did not close; BMC found no counterexample |
| `pe_core` | `miter` + `sat -seq 4` | BOUNDED depth 4 | `src/pe_imem.v` is bound to `formal/equiv/sram_stub.v`; Hardcaml keeps its behavioral RAM. BMC found no counterexample |

`pe_core` does not instantiate the foundry SRAM model. The stub implements the
`RM_IHPSG13_1P_256x16_c2_bm_bist` port list with a 256x16 synchronous memory so
the gold side has defined read data. Hardcaml `pe_imem` is a behavioral RAM
with the same falling-edge input capture. The bounded check compares chip
outputs under that abstraction.

## Negative mutation test

The default run copies `src/pe_alu.v` to a temporary directory, changes
`a & y` into `a | y`, and requires Yosys to reject the mutated gold module.
`src/` is left unchanged.

```
mutated src/pe_alu.v AND->OR in /tmp/pe_alu_mut_.../pe_alu.v; suite status=FAIL; yosys_caught=True
MUTATION CAUGHT
```
