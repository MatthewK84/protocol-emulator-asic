(* 16-bit down counter. Programmed 0 means 65536 cycles. *)

open Hardcaml
open Signal

module I = struct
  type 'a t =
    { clk : 'a
    ; rst_n : 'a
    ; load : 'a
    ; tick : 'a
    ; load_val : 'a [@bits 16]
    }
  [@@deriving sexp_of, hardcaml]
end

module O = struct
  type 'a t =
    { expired : 'a
    ; remain : 'a [@bits 16]
    ; count : 'a [@bits 17]
    }
  [@@deriving sexp_of, hardcaml]
end

let load_ext load_val =
  mux2 (load_val ==:. 0) (Pe_util.u 65536 17) (uresize load_val 17)

let count_next load tick armed load_val prev =
  mux2 load (load_ext load_val)
    (mux2 (tick &: armed &: (prev <>:. 0)) (prev -:. 1) prev)

let create _scope (i : _ I.t) : _ O.t =
  let spec = Pe_util.spec i.clk i.rst_n in
  let count = wire 17 -- "count" in
  let armed = wire 1 -- "armed" in
  count <== reg spec ~enable:vdd (count_next i.load i.tick armed i.load_val count);
  armed <== reg spec ~enable:vdd (mux2 i.load vdd armed);
  { O.expired = armed &: (count ==:. 0); remain = select count 15 0; count }

let hierarchical scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"pe_watchdog" create i
