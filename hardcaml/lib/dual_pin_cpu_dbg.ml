(* Tiny Tapeout top with architectural debug taps for differential co-sim. *)

open Hardcaml
open Signal

module I = Dual_pin_cpu.I

module O = struct
  type 'a t =
    { uo_out : 'a [@bits 8]
    ; uio_out : 'a [@bits 8]
    ; uio_oe : 'a [@bits 8]
    ; pc0 : 'a [@bits 8]
    ; pc1 : 'a [@bits 8]
    ; regs0 : 'a [@bits 64]
    ; regs1 : 'a [@bits 64]
    ; tx0_lvl : 'a [@bits 3]
    ; tx1_lvl : 'a [@bits 3]
    ; rx0_lvl : 'a [@bits 3]
    ; rx1_lvl : 'a [@bits 3]
    ; crc0 : 'a [@bits 32]
    ; crc1 : 'a [@bits 32]
    ; wd0 : 'a [@bits 17]
    ; wd1 : 'a [@bits 17]
    ; trig : 'a [@bits 4]
    ; tset0 : 'a [@bits 4]
    ; tclr0 : 'a [@bits 4]
    ; tset1 : 'a [@bits 4]
    ; tclr1 : 'a [@bits 4]
    ; ins0 : 'a [@bits 16]
    ; ins1 : 'a [@bits 16]
    ; buf_cfg : 'a [@bits 14]
    ; txb : 'a [@bits 22]
    ; rxb : 'a [@bits 22]
    }
  [@@deriving sexp_of, hardcaml]
end

let create scope (i : _ I.t) : _ O.t =
  let rst_n_i = i.rst_n &: i.ena in
  let ui_sync = Dual_pin_cpu.sync_bus scope i.clk rst_n_i i.ui_in 1 in
  let uio_sync = Dual_pin_cpu.sync_bus scope i.clk rst_n_i i.uio_in 0 in
  let o =
    Pe_core.hierarchical_dbg scope
      { Pe_core.I.clk = i.clk; rst_n = i.rst_n; ena = i.ena; ui_sync; uio_sync }
  in
  { O.uo_out = o.uo_out
  ; uio_out = o.uio_out
  ; uio_oe = o.uio_oe
  ; pc0 = o.pc0
  ; pc1 = o.pc1
  ; regs0 = o.regs0
  ; regs1 = o.regs1
  ; tx0_lvl = o.tx0_lvl
  ; tx1_lvl = o.tx1_lvl
  ; rx0_lvl = o.rx0_lvl
  ; rx1_lvl = o.rx1_lvl
  ; crc0 = o.crc0
  ; crc1 = o.crc1
  ; wd0 = o.wd0
  ; wd1 = o.wd1
  ; trig = o.trig
  ; tset0 = o.tset0
  ; tclr0 = o.tclr0
  ; tset1 = o.tset1
  ; tclr1 = o.tclr1
  ; ins0 = o.ins0
  ; ins1 = o.ins1
  ; buf_cfg = o.buf_cfg
  ; txb = o.txb
  ; rxb = o.rxb
  }
