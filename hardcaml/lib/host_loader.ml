(* SPI-like host loader. Mode 0, MSB first. Matches src/host_loader.v. *)

open Hardcaml

module I = Host_loader_intf.I
module O = Host_loader_intf.O

let create scope i = Host_loader_create.create scope i

let hierarchical scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"host_loader" create i
