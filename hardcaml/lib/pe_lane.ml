(* One cycle-exact programmable pin engine. Matches src/pe_lane.v. *)

open Hardcaml
open Signal

module I = Pe_lane_intf.I
module O = Pe_lane_intf.O

let local_rst_n = Pe_lane_intf.local_rst_n
let active = Pe_lane_intf.active

let pin_shift osr msb = mux2 msb (sll osr 1) (srl osr 1)

let isr_shift isr pin msb =
  mux2 msb
    ((sll isr 1) |: uresize pin 8)
    ((srl isr 1) |: sll (uresize pin 8) 7)

let create ~reset_pc scope i = Pe_lane_body.create ~reset_pc scope i

let hierarchical ~reset_pc scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"pe_lane" (create ~reset_pc) i
