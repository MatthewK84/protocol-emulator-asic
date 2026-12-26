(* Programmable bit-serial CRC / LFSR. Width 1..32, optional reflect. *)

open Hardcaml
open Signal

module I = struct
  type 'a t =
    { clk : 'a
    ; rst_n : 'a
    ; init_pulse : 'a
    ; step_pulse : 'a
    ; step_bit : 'a
    ; poly : 'a [@bits 32]
    ; init_val : 'a [@bits 32]
    ; xorout : 'a [@bits 32]
    ; width : 'a [@bits 6]
    ; refin : 'a
    ; refout : 'a
    }
  [@@deriving sexp_of, hardcaml]
end

module O = struct
  type 'a t =
    { crc_raw : 'a [@bits 32]
    ; crc_out : 'a [@bits 32]
    }
  [@@deriving sexp_of, hardcaml]
end

let w_sat width =
  mux2 (width ==:. 0) (Pe_util.u 1 6)
    (mux2 (width >: Pe_util.u 32 6) (Pe_util.u 32 6) width)

let mask_of_width w_sat =
  let sh = uresize w_sat 5 in
  let shifted =
    mux sh
      [ ones 32
      ; sll (one 32) 1
      ; sll (one 32) 2
      ; sll (one 32) 3
      ; sll (one 32) 4
      ; sll (one 32) 5
      ; sll (one 32) 6
      ; sll (one 32) 7
      ; sll (one 32) 8
      ; sll (one 32) 9
      ; sll (one 32) 10
      ; sll (one 32) 11
      ; sll (one 32) 12
      ; sll (one 32) 13
      ; sll (one 32) 14
      ; sll (one 32) 15
      ; sll (one 32) 16
      ; sll (one 32) 17
      ; sll (one 32) 18
      ; sll (one 32) 19
      ; sll (one 32) 20
      ; sll (one 32) 21
      ; sll (one 32) 22
      ; sll (one 32) 23
      ; sll (one 32) 24
      ; sll (one 32) 25
      ; sll (one 32) 26
      ; sll (one 32) 27
      ; sll (one 32) 28
      ; sll (one 32) 29
      ; sll (one 32) 30
      ; sll (one 32) 31
      ]
  in
  mux2 (w_sat ==:. 32) (ones 32) (shifted -: one 32)

let reflect32 crc_masked msb_idx w_sat =
  let bit_i i =
    let src = msb_idx -: Pe_util.u i 5 in
    mux2 (Pe_util.u i 6 <: w_sat) (mux src (bits_lsb crc_masked)) gnd
  in
  concat_lsb (Stdlib.List.init 32 bit_i)

let crc_step crc poly refin step_bit msb lsb mask =
  let fb = mux2 refin (lsb ^: step_bit) (msb ^: step_bit) in
  let shifted = mux2 refin (srl crc 1) (sll crc 1) in
  (shifted ^: mux2 fb poly (zero 32)) &: mask

let crc_next init_pulse step_pulse init_val stepped mask prev =
  mux2 init_pulse (init_val &: mask) (mux2 step_pulse stepped prev)

let create _scope (i : _ I.t) : _ O.t =
  let spec = Pe_util.spec i.clk i.rst_n in
  let ws = w_sat i.width in
  let mask = mask_of_width ws in
  let msb_idx = select ws 4 0 -: one 5 in
  let crc = wire 32 -- "crc" in
  let msb = mux msb_idx (bits_lsb crc) in
  let lsb = bit crc 0 in
  let stepped = crc_step crc i.poly i.refin i.step_bit msb lsb mask in
  let nxt = crc_next i.init_pulse i.step_pulse i.init_val stepped mask crc in
  crc <== reg spec ~enable:vdd nxt;
  let crc_masked = crc &: mask in
  let crc_ref = reflect32 crc_masked msb_idx ws in
  let crc_out = mux2 i.refout crc_ref crc_masked ^: (i.xorout &: mask) in
  { O.crc_raw = crc; crc_out }

let hierarchical scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"pe_crc" create i
