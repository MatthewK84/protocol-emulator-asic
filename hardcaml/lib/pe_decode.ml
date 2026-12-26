(* Static field decode of one 16-bit instruction word. *)

open Hardcaml
open Signal

module I = struct
  type 'a t = { instr : 'a [@bits 16] } [@@deriving sexp_of, hardcaml]
end

module O = struct
  type 'a t =
    { opcode : 'a [@bits 5]
    ; f_rrr : 'a [@bits 3]
    ; f_sss : 'a [@bits 3]
    ; f_pin : 'a [@bits 2]
    ; f_bit : 'a
    ; f_imm8 : 'a [@bits 8]
    ; f_imm5 : 'a [@bits 5]
    ; f_mode2 : 'a [@bits 2]
    ; illegal : 'a
    }
  [@@deriving sexp_of, hardcaml]
end

let create _scope (i : _ I.t) : _ O.t =
  let instr = i.instr in
  let opcode = select instr 15 11 in
  { O.opcode
  ; f_rrr = select instr 10 8
  ; f_sss = select instr 7 5
  ; f_pin = select instr 10 9
  ; f_bit = bit instr 8
  ; f_imm8 = select instr 7 0
  ; f_imm5 = select instr 4 0
  ; f_mode2 = select instr 10 9
  ; illegal = opcode >: Pe_util.u Pe_isa.op_max 5
  }

let hierarchical scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"pe_decode" create i
