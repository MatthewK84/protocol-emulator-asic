(* Combinational 8-bit ALU. Shift amount 0 is treated as 1. *)

open Hardcaml
open Signal

module I = struct
  type 'a t =
    { op : 'a [@bits 3]
    ; a : 'a [@bits 8]
    ; y : 'a [@bits 8]
    ; imm5 : 'a [@bits 5]
    }
  [@@deriving sexp_of, hardcaml]
end

module O = struct
  type 'a t = { result : 'a [@bits 8] } [@@deriving sexp_of, hardcaml]
end

let shamt imm5 =
  let lo = select imm5 2 0 in
  mux2 (lo ==:. 0) (Pe_util.u 1 3) lo

let shift_left a sh =
  mux sh [ a; sll a 1; sll a 2; sll a 3; sll a 4; sll a 5; sll a 6; sll a 7 ]

let shift_right a sh =
  mux sh [ a; srl a 1; srl a 2; srl a 3; srl a 4; srl a 5; srl a 6; srl a 7 ]

let create _scope (i : _ I.t) : _ O.t =
  let sh = shamt i.imm5 in
  let imm8 = uresize i.imm5 8 in
  let result =
    mux i.op
      [ shift_left i.a sh
      ; shift_right i.a sh
      ; i.a &: i.y
      ; i.a |: i.y
      ; i.a ^: i.y
      ; i.a +: imm8
      ; i.a -: imm8
      ; ~:(i.a)
      ]
  in
  { O.result }

let hierarchical scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"pe_alu" create i
