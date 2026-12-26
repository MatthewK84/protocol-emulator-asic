(* Dual-lane core matching src/pe_core.v. *)

open Hardcaml

module I = Pe_core_intf.I
module O = Pe_core_intf.O

let create scope i = Pe_core_body.create scope i

let hierarchical scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"pe_core" create i
