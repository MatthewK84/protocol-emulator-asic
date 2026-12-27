(* Eight 8-bit registers. Synchronous write, asynchronous read. *)

open Hardcaml
open Signal

module I = struct
  type 'a t =
    { clk : 'a
    ; rst_n : 'a
    ; we : 'a
    ; waddr : 'a [@bits 3]
    ; wdata : 'a [@bits 8]
    ; raddr : 'a [@bits 3]
    ; raddr2 : 'a [@bits 3]
    }
  [@@deriving sexp_of, hardcaml]
end

module O = struct
  type 'a t =
    { rdata : 'a [@bits 8]
    ; rdata2 : 'a [@bits 8]
    ; acc : 'a [@bits 8]
    ; xreg : 'a [@bits 8]
    ; yreg : 'a [@bits 8]
    ; osr : 'a [@bits 8]
    ; isr : 'a [@bits 8]
    ; cnt : 'a [@bits 8]
    ; wdl : 'a [@bits 8]
    ; wdh : 'a [@bits 8]
    }
  [@@deriving sexp_of, hardcaml]
end

let rf_next we waddr wdata idx prev =
  mux2 (we &: (waddr ==:. idx)) wdata prev

let rf_reg spec we waddr wdata idx name =
  reg_fb spec ~width:8 ~f:(rf_next we waddr wdata idx) -- name

let create _scope (i : _ I.t) : _ O.t =
  let spec = Pe_util.spec i.clk i.rst_n in
  let r0 = rf_reg spec i.we i.waddr i.wdata 0 "r0" in
  let r1 = rf_reg spec i.we i.waddr i.wdata 1 "r1" in
  let r2 = rf_reg spec i.we i.waddr i.wdata 2 "r2" in
  let r3 = rf_reg spec i.we i.waddr i.wdata 3 "r3" in
  let r4 = rf_reg spec i.we i.waddr i.wdata 4 "r4" in
  let r5 = rf_reg spec i.we i.waddr i.wdata 5 "r5" in
  let r6 = rf_reg spec i.we i.waddr i.wdata 6 "r6" in
  let r7 = rf_reg spec i.we i.waddr i.wdata 7 "r7" in
  let regs = [ r0; r1; r2; r3; r4; r5; r6; r7 ] in
  { O.rdata = Pe_util.rf_read regs i.raddr
  ; rdata2 = Pe_util.rf_read regs i.raddr2
  ; acc = r0
  ; xreg = r1
  ; yreg = r2
  ; osr = r3
  ; isr = r4
  ; cnt = r5
  ; wdl = r6
  ; wdh = r7
  }

let hierarchical scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"pe_regfile" create i
