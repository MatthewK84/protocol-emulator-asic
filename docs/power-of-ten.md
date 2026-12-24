# Power of Ten compliance

This matrix maps Holzmann's ten rules onto the Verilog RTL and the Rust
toolchain. Evidence is the source and the checks that were actually run.

| Rule | RTL evidence | Rust evidence |
| --- | --- | --- |
| 1. Simple control flow | Explicit lane states in `pe_lane.v`; no combinational loops intended; host and FIFO FSMs are linear | No recursion; CLI and assembler use bounded loops |
| 2. Fixed loop bounds | FIFO depth 4; watchdog max 65536; IMEM generate loop is 256; CRC reflect loop is 32 | Assembler caps source lines, labels, and IMEM size; simulator caps cycles |
| 3. No dynamic memory | Fixed arrays, FIFOs, and register files only | Fixed `[u16; 256]` images and fixed label tables; no post-init heap growth in the core path |
| 4. Short modules | Most modules stay near 60 lines of active logic. Justified exceptions: `pe_lane.v` keeps the cycle-exact execute case together; `host_loader.v` keeps the SPI command parser together | Functions are split by assemble, disassemble, check, and simulate |
| 5. Assertions | `` `ifdef FORMAL `` assertions in FIFO, watchdog, CRC, lane, loader, and top | `cargo test` checks encodings, assembly, and a short simulation; checker rejects illegal opcodes |
| 6. Smallest scope | Localparams and internal wires stay inside each module | `#![forbid(unsafe_code)]`; modules expose only the CLI surface |
| 7. Check inputs and returns | Host rejects illegal opcodes, bad lane indices, and TX pushes into a full FIFO; FIFO ignores overflow/underflow | Every `Result`/`Option` from parse and I/O is checked; ISA operands are validated |
| 8. Minimal preprocessor | Typed localparams in `pe_isa.vh` and `pe_host.vh`; no token pasting | No `macro_rules!` |
| 9. Restricted pointers | Static muxes and fixed instruction decoding | `forbid(unsafe_code)`; no raw pointers, function pointers, or `dyn` dispatch |
| 10. Zero warnings | `iverilog -Wall` compile and `verilator --lint-only -Wall -Wno-DECLFILENAME` both completed clean locally. `DECLFILENAME` is waived because Tiny Tapeout requires the top file to be named `project.v` | `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, and `cargo test` passed locally |

## Justified exceptions

- `pe_lane.v` exceeds a 60-line budget because splitting the single-cycle
  execute path across files would hide the ISA timing contract.
- `host_loader.v` exceeds that budget because the SPI byte counter, command
  decoder, and response mux share one bounded transaction state.
- Verilator `DECLFILENAME` is disabled for the Tiny Tapeout top-level filename.
