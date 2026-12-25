# Power of Ten compliance

This matrix maps Holzmann's ten rules (NASA/JPL, June 2006) onto the Verilog
RTL and the Rust toolchain. Evidence is the source and the checks that were
actually run.

Automated gate: `python3 scripts/power_of_ten_audit.py` in CI job
`power_of_ten`. Length is counted in code lines (blank and comment-only lines
ignored) from the function, task, or `always` header through the matching end.
`hardcaml/` is skipped with a note when the directory is absent and is scanned
automatically once it exists.

Status ratings: `Enforced`, `Partial`, or `N/A (HDL)`.

| Rule | Summary | Status | Automated check | Waivers |
| --- | --- | --- | --- | --- |
| 1 | Simple control flow; no goto, setjmp/longjmp, or recursion | Partial | `R1_RECURSION` in `power_of_ten` (direct Rust self-calls). RTL FSMs are explicit; Verilog has no recursion. Indirect recursion is not proven. | none |
| 2 | Every loop has a fixed, statically provable upper bound | Partial | `R2_UNBOUNDED_LOOP` in `power_of_ten` (`while true`, `loop {`, `while(1)`, `forever`, unconstrained `for`). FIFO depth 4; watchdog max 65536; CRC reflect loop is 32; assembler caps source lines, labels, and IMEM size; simulator caps cycles. Iterator `for` over host input is bounded by runtime caps, not a compile-time trip count. | none |
| 3 | No dynamic memory allocation after initialization | Partial | `R3_HEAP` in `power_of_ten`. RTL uses fixed arrays, FIFOs, and register files. `Box`/`Vec`/`HashMap` constructors fail the gate. Host `String`/`format!` is reported and waived because `toolchain/` is a host CLI. | `toolchain/src` `R3_HEAP` `host-cli` |
| 4 | Functions / blocks short enough for one printed page (~60 lines) | Partial | `R4_LENGTH` in `power_of_ten` (limit 60 code lines). | `src/pe_lane.v` `always@243`; `src/pe_lane.v` `always@331`; `src/host_loader.v` `always@142`; `toolchain/src/asm.rs` `encode_line`; `toolchain/src/sim.rs` `do_exec` |
| 5 | Assertion density averages at least two assertions per function | Partial | `R5_ASSERT_DENSITY` in `power_of_ten`. Each `src/*.v` module needs >= 2 `assert` / `$fatal` / `$error`. Each `toolchain/src` file with functions needs >= 2 sanity checks (`Err`, `if`, `match`, bounds, `assert!`). Per-function `assert!` density is reported, not met. | `src/sram_bb.v` `R5_ASSERT_DENSITY`; `toolchain/src` `R5_ASSERT_DENSITY` `per-function` |
| 6 | Data objects declared at the smallest possible scope | Partial | No dedicated scope checker. RTL localparams and internal wires stay inside each module. Rust uses `#![forbid(unsafe_code)]` and a small CLI surface. | none |
| 7 | Check return values and validate parameters | Partial | Host rejects illegal opcodes, bad lane indices, and TX pushes into a full FIFO; FIFO ignores overflow/underflow. Rust `Result`/`Option` from parse and I/O is checked; ISA operands are validated. `power_of_ten` counts those checks in the density report. | none |
| 8 | Preprocessor limited to includes and simple macros | Partial | `R8_PREPROC` in `power_of_ten` counts `` `define `` / `` `ifdef `` / `` `ifndef `` outside include guards, `pe_isa.vh`, `pe_host.vh`, and `` `ifdef FORMAL `` assertion regions. | `src/sram_bb.v` `R8_PREPROC` `` `ifndef SIM `` |
| 9 | Restrict pointers; no function pointers | N/A (HDL) / Enforced (Rust) | Pointers do not exist in the synthesizable RTL. Rust: `forbid(unsafe_code)`; no raw pointers, function pointers, or `dyn` dispatch. Covered by `rust` (`clippy -D warnings`) rather than a pointer AST walk. | none |
| 10 | Compile with all warnings enabled; zero warnings; daily static analysis | Enforced | CI jobs `lint` (`iverilog -g2005 -Wall`, `verilator --lint-only -Wall`) and `rust` (`cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test`). `power_of_ten` adds the Power of Ten source audit. | none in `WAIVERS`. Verilator `DECLFILENAME` stays disabled in `lint` because Tiny Tapeout requires the top file to be named `project.v`. |

Forbidden Verilog constructs in `src/*.v` are also gated by `power_of_ten`:
`R_LATCH` (combinational `always` heuristic), `R_DELAY` (`#` delays outside
comments/strings; parameter overrides such as `pe_lane #(.RESET_PC(...))` are
not delays), `R_IMPLICIT_NET` (`` `default_nettype none `` is present in every
`src/*.v` file), and `R_INITIAL` (synthesizable `initial` blocks). Formal-only
`` `ifdef FORMAL `` `initial` statements used by SymbiYosys are excluded from
the synthesizable scan.

## Documented waivers

These entries match `WAIVERS` in `scripts/power_of_ten_audit.py` 1:1. A waiver
that names a missing file, or a rule that no longer fires, fails the audit.

| File | Rule | Symbol | Reason |
| --- | --- | --- | --- |
| `src/pe_lane.v` | `R4_LENGTH` | `always@243` | Register-file write decode stays in one combinational always so the single-cycle ISA writeback contract is visible in one place. |
| `src/pe_lane.v` | `R4_LENGTH` | `always@331` | The cycle-exact execute case is kept together; splitting it across files would hide the ISA timing contract. |
| `src/host_loader.v` | `R4_LENGTH` | `always@142` | SPI byte counter, command decoder, and response mux share one bounded host transaction state. |
| `toolchain/src/asm.rs` | `R4_LENGTH` | `encode_line` | Mnemonic dispatch is one match over the published ISA; splitting it would duplicate operand checks across files. Host assembler, not on-chip runtime. |
| `toolchain/src/sim.rs` | `R4_LENGTH` | `do_exec` | Cycle-accurate execute match mirrors `pe_lane.v` so the simulator and RTL stay comparable. Host simulator, not on-chip runtime. |
| `src/sram_bb.v` | `R8_PREPROC` | `` `ifndef SIM `` | Black-box SRAM declaration is compiled for synthesis/lint and skipped when `SIM` selects the IHP behavioural model. |
| `src/sram_bb.v` | `R5_ASSERT_DENSITY` | `RM_IHPSG13_1P_256x16_c2_bm_bist` | Empty black-box stub with no sequential logic; assertions live in `pe_imem.v`, which instantiates the macros. |
| `toolchain/src` | `R5_ASSERT_DENSITY` | `per-function` | Holzmann asks for two assertions per function. The host toolchain uses Result/match/bounds checks and `cargo test` rather than `assert!` in every function. File-level sanity density is enforced; per-function assert density is Partial. |
| `toolchain/src` | `R3_HEAP` | `host-cli` | `toolchain/` is a host CLI, assembler, and simulator. `String`, `format!`, and `to_string` allocate on the host. Core images stay fixed `[u16; 256]` arrays. This is not an on-chip runtime path. |

Issue: https://github.com/MatthewK84/protocol-emulator-asic/issues/18

## Justified exceptions

- `pe_lane.v` exceeds a 60-line budget because splitting the single-cycle
  execute path across files would hide the ISA timing contract. The
  register-file writeback `always` is waived for the same reason.
- `host_loader.v` exceeds that budget because the SPI byte counter, command
  decoder, and response mux share one bounded transaction state.
- `encode_line` and `do_exec` exceed 60 code lines in the host toolchain.
- Verilator `DECLFILENAME` is disabled for the Tiny Tapeout top-level filename.

## RTL and Rust evidence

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
