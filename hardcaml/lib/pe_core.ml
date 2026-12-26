(* Dual-lane core matching src/pe_core.v. *)

open Hardcaml

module I = Pe_core_intf.I
module O = Pe_core_intf.O
module Dbg = Pe_core_intf.Dbg

let create_dbg scope i = Pe_core_body.create scope i

let create scope i =
  let d = create_dbg scope i in
  { O.uo_out = d.uo_out; uio_out = d.uio_out; uio_oe = d.uio_oe }

let hierarchical scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"pe_core" create i

let hierarchical_dbg scope i =
  let module H = Hierarchy.In_scope (I) (Dbg) in
  H.hierarchical ~scope ~name:"pe_core_dbg" create_dbg i
