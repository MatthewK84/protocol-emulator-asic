(* Shared Hardcaml helpers. Active-low rst_n matches the Verilog RTL. *)

open Hardcaml
open Signal

let spec clk rst_n = Reg_spec.create () ~clock:clk ~clear:(~:rst_n)

let spec_clear clk clear = Reg_spec.create () ~clock:clk ~clear

let spec_clear_to clk clear value =
  Reg_spec.override (spec_clear clk clear) ~clear_to:value

let u n w = Signal.of_int ~width:w n

let bit1 b = if b then vdd else gnd

let pin4 pins idx =
  mux idx [ bit pins 0; bit pins 1; bit pins 2; bit pins 3 ]

let write_bit4 vec idx value =
  concat_msb
    [ mux2 (idx ==:. 3) value (bit vec 3)
    ; mux2 (idx ==:. 2) value (bit vec 2)
    ; mux2 (idx ==:. 1) value (bit vec 1)
    ; mux2 (idx ==:. 0) value (bit vec 0)
    ]

let rf_read regs addr = mux addr regs

let hold_or clear_n enable next prev = mux2 (clear_n &: enable) next prev
