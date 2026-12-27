(* Per-clock edge history and majority; per-SYNC NRZI, stuffing, Manchester. *)

open Hardcaml
open Signal

module I = struct
  type 'a t =
    { clk : 'a
    ; rst_n : 'a
    ; sample_en : 'a
    ; pin_sample : 'a
    ; clear : 'a
    ; osr_cfg : 'a [@bits 3]
    ; bit_strobe : 'a
    ; bit_man : 'a
    ; bit_pin : 'a
    ; bit_clear : 'a
    }
  [@@deriving sexp_of, hardcaml]
end

module O = struct
  type 'a t =
    { rise : 'a
    ; fall : 'a
    ; any_edge : 'a
    ; nrzi_bit : 'a
    ; stuff_drop : 'a
    ; stuff_err : 'a
    ; man_bit : 'a
    ; man_viol : 'a
    ; maj_bit : 'a
    ; ones_run : 'a [@bits 3]
    }
  [@@deriving sexp_of, hardcaml]
end

let osr_n osr_cfg =
  mux2 (osr_cfg ==:. 0) (Pe_util.u 1 4)
    (mux2 (osr_cfg ==:. 1) (Pe_util.u 2 4)
       (mux2 (osr_cfg ==:. 2) (Pe_util.u 4 4) (Pe_util.u 8 4)))

let ones_next bit1 ones =
  mux2 bit1 (mux2 (ones <>:. 7) (ones +:. 1) ones) (zero 3)

(* Edge history and majority vote. Advances every enabled clock. *)
let per_clock (i : _ I.t) =
  let spec = Pe_util.spec_clear i.clk (~:(i.rst_n) |: i.clear) in
  let en = i.sample_en in
  let os_cnt = wire 4 -- "os_cnt" in
  let os_ones = wire 4 -- "os_ones" in
  let n = osr_n i.osr_cfg in
  let os_done = (os_cnt +:. 1) >=: n in
  let os_sum = os_ones +: uresize i.pin_sample 4 in
  let prev = reg spec ~enable:en i.pin_sample -- "prev" in
  os_cnt <== reg spec ~enable:en (mux2 os_done (zero 4) (os_cnt +:. 1));
  os_ones <== reg spec ~enable:en (mux2 os_done (zero 4) os_sum);
  let maj_hold =
    reg spec ~enable:(en &: os_done) (os_sum >: uresize (srl n 1) 4) -- "maj_hold"
  in
  prev, maj_hold

(* NRZI, stuffing, and Manchester state. Advances once per SYNC instruction. *)
let per_bit (i : _ I.t) =
  let spec = Pe_util.spec_clear i.clk (~:(i.rst_n) |: i.bit_clear) in
  let man = i.bit_strobe &: i.bit_man in
  let nrz = i.bit_strobe &: ~:(i.bit_man) in
  let nrzi_prev = reg spec ~enable:nrz i.bit_pin -- "nrzi_prev" in
  let nrzi_bit = i.bit_pin ==: nrzi_prev in
  let ones = wire 3 -- "ones" in
  ones <== reg spec ~enable:nrz (ones_next nrzi_bit ones);
  let full = ones >=:. 6 in
  let drop_q = reg spec ~enable:nrz full -- "drop_q" in
  let err_q = reg spec ~enable:nrz (full &: nrzi_bit) -- "err_q" in
  let man_phase = wire 1 -- "man_phase" in
  man_phase <== reg spec ~enable:man ~:man_phase;
  let man_first = reg spec ~enable:man i.bit_pin -- "man_first" in
  let viol = man_phase &: (man_first ==: i.bit_pin) in
  nrzi_bit, ones, drop_q, err_q, viol

let create _scope (i : _ I.t) : _ O.t =
  let prev, maj_hold = per_clock i in
  let nrzi_bit, ones, drop_q, err_q, viol = per_bit i in
  let rise = i.sample_en &: i.pin_sample &: ~:prev in
  let fall = i.sample_en &: ~:(i.pin_sample) &: prev in
  { O.rise
  ; fall
  ; any_edge = rise |: fall
  ; nrzi_bit
  ; stuff_drop = drop_q
  ; stuff_err = err_q
  ; man_bit = i.bit_pin
  ; man_viol = viol
  ; maj_bit = maj_hold
  ; ones_run = ones
  }

let hierarchical scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"pe_edge_sync" create i
