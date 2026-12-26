(* pe_core pin packing and host status bytes. *)

open Hardcaml
open Signal

let status tmo1 tmo0 host_fault fault0 fault1 rx1_empty rx0_empty halt1 halt0 ready =
  tmo1 @: tmo0 @: (host_fault |: fault0 |: fault1) @: ~:rx1_empty @: ~:rx0_empty @: halt1
  @: halt0 @: ready

let fault_byte fault1 fault0 host_fault =
  (zero 4) @: fault1 @: fault0 @: host_fault @: gnd

let uo ena miso ready halt0 halt1 rx0_empty rx1_empty any_trig cycle_cnt =
  mux2 ena
    ((bit cycle_cnt 8) @: any_trig @: ~:rx1_empty @: ~:rx0_empty @: halt1 @: halt0 @: ready
   @: miso)
    (zero 8)

let uio ena pin_out1 pin_out0 = mux2 ena (pin_out1 @: pin_out0) (zero 8)
let oe ena pin_oe1 pin_oe0 = mux2 ena (pin_oe1 @: pin_oe0) (zero 8)
