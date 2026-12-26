# Hardcaml Dual-Engine Pin CPU v2

Independent OCaml/Hardcaml reference model of the Power-of-Ten RTL in `src/`.
The generated Verilog is for equivalence checking only. The Tiny Tapeout
implementation remains `src/*.v`.

## Pinned toolchain

- OCaml 5.2.1
- dune 3.x
- opam packages: `hardcaml`, `hardcaml_waveterm`, `core`, `ppx_hardcaml`, `ppx_expect`

## Setup

```sh
opam switch create 5.2.1
eval $(opam env)
opam install -y dune hardcaml hardcaml_waveterm core ppx_hardcaml ppx_expect
```

## Build, test, emit

```sh
cd hardcaml
dune build
dune runtest
dune exec ./bin/emit_verilog.exe -- /tmp/hc_verilog
```

Yosys and Verilator checks used by CI:

```sh
yosys -p 'read_verilog /tmp/hc_verilog/*.v; hierarchy -check; proc'
verilator --lint-only -Wall --top-module pe_alu /tmp/hc_verilog/pe_alu.v
```

Reset is active-low `rst_n`, matching the Verilog. Lane 0 resets to PC 0 and
lane 1 resets to PC 128.

Cycle-by-cycle differential co-simulation against `src/` and the Rust
simulator is documented in `docs/verification.md`:

```sh
eval $(opam env)
python3 scripts/diff_cosim.py
python3 scripts/diff_cosim.py --inject-fault
```

Formal equivalence against `src/` is:

```sh
eval $(opam env)
python3 formal/equiv/run_equiv.py
```
