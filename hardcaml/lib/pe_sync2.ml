(* Two-flop synchronizer. RST_VAL defaults to 0; CS_N uses 1. *)

open Hardcaml
open Signal

module I = struct
  type 'a t =
    { clk : 'a
    ; rst_n : 'a
    ; async_in : 'a
    }
  [@@deriving sexp_of, hardcaml]
end

module O = struct
  type 'a t = { sync_out : 'a } [@@deriving sexp_of, hardcaml]
end

let create ?(rst_val = 0) _scope (i : _ I.t) : _ O.t =
  let spec = Pe_util.spec_clear_to i.clk (~:(i.rst_n)) (Pe_util.u rst_val 1) in
  let stage0 = reg spec ~enable:vdd i.async_in in
  let stage1 = reg spec ~enable:vdd stage0 in
  { O.sync_out = stage1 }

let hierarchical ?(rst_val = 0) scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"pe_sync2" (create ~rst_val) i
