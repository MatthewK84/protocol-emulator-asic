(* Tiny Tapeout top matching tt_um_matthewk84_dual_pin_cpu / pe_core ports. *)

open Hardcaml
open Signal

module I = struct
  type 'a t =
    { ui_in : 'a [@bits 8]
    ; uio_in : 'a [@bits 8]
    ; ena : 'a
    ; clk : 'a
    ; rst_n : 'a
    }
  [@@deriving sexp_of, hardcaml]
end

module O = struct
  type 'a t =
    { uo_out : 'a [@bits 8]
    ; uio_out : 'a [@bits 8]
    ; uio_oe : 'a [@bits 8]
    }
  [@@deriving sexp_of, hardcaml]
end

let sync_bit scope clk rst_n async_in rst_val =
  (Pe_sync2.hierarchical ~rst_val scope { Pe_sync2.I.clk; rst_n; async_in }).sync_out

let sync_bus scope clk rst_n bus hi_rst =
  let b i = bit bus i in
  let s i rst = sync_bit scope clk rst_n (b i) rst in
  (s 7 0) @: (s 6 0) @: (s 5 0) @: (s 4 0) @: (s 3 0) @: (s 2 0) @: (s 1 hi_rst) @: (s 0 0)

let create scope (i : _ I.t) : _ O.t =
  let rst_n_i = i.rst_n &: i.ena in
  let ui_sync = sync_bus scope i.clk rst_n_i i.ui_in 1 in
  let uio_sync = sync_bus scope i.clk rst_n_i i.uio_in 0 in
  let o =
    Pe_core.hierarchical scope
      { Pe_core.I.clk = i.clk; rst_n = i.rst_n; ena = i.ena; ui_sync; uio_sync }
  in
  { O.uo_out = o.uo_out; uio_out = o.uio_out; uio_oe = o.uio_oe }

let hierarchical scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"tt_um_matthewk84_dual_pin_cpu" create i
