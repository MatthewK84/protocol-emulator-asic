(* Four-line cross-lane trigger bus. SET holds a line high until CLR. *)

open Hardcaml
open Signal

module I = struct
  type 'a t =
    { clk : 'a
    ; rst_n : 'a
    ; set0 : 'a [@bits 4]
    ; clr0 : 'a [@bits 4]
    ; set1 : 'a [@bits 4]
    ; clr1 : 'a [@bits 4]
    ; ext_trig : 'a
    }
  [@@deriving sexp_of, hardcaml]
end

module O = struct
  type 'a t =
    { trig : 'a [@bits 4]
    ; any_trig : 'a
    }
  [@@deriving sexp_of, hardcaml]
end

let line_next prev set clr = (prev |: set) &: ~:clr

let create _scope (i : _ I.t) : _ O.t =
  let spec = Pe_util.spec i.clk i.rst_n in
  let lines = wire 4 -- "lines" in
  let n0 = line_next (bit lines 0) (bit i.set0 0 |: bit i.set1 0 |: i.ext_trig)
             (bit i.clr0 0 |: bit i.clr1 0) in
  let n1 = line_next (bit lines 1) (bit i.set0 1 |: bit i.set1 1)
             (bit i.clr0 1 |: bit i.clr1 1) in
  let n2 = line_next (bit lines 2) (bit i.set0 2 |: bit i.set1 2)
             (bit i.clr0 2 |: bit i.clr1 2) in
  let n3 = line_next (bit lines 3) (bit i.set0 3 |: bit i.set1 3)
             (bit i.clr0 3 |: bit i.clr1 3) in
  lines <== reg spec ~enable:vdd (concat_msb [ n3; n2; n1; n0 ]);
  { O.trig = lines; any_trig = reduce ~f:( |: ) (bits_lsb lines) }

let hierarchical scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"pe_trig" create i
