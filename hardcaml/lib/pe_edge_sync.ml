(* Edge history, NRZI, stuff count, Manchester, majority oversample. *)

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
    }
  [@@deriving sexp_of, hardcaml]
end

module O = struct
  type 'a t =
    { rise : 'a
    ; fall : 'a
    ; any_edge : 'a
    ; nrzi_bit : 'a
    ; stuff_err : 'a
    ; man_bit : 'a
    ; maj_bit : 'a
    ; ones_run : 'a [@bits 3]
    }
  [@@deriving sexp_of, hardcaml]
end

let osr_n osr_cfg =
  mux2 (osr_cfg ==:. 0) (Pe_util.u 1 4)
    (mux2 (osr_cfg ==:. 1) (Pe_util.u 2 4)
       (mux2 (osr_cfg ==:. 2) (Pe_util.u 4 4) (Pe_util.u 8 4)))

let ones_next pin ones =
  mux2 pin (mux2 (ones <>:. 7) (ones +:. 1) ones) (zero 3)

let create _scope (i : _ I.t) : _ O.t =
  let clr = ~:(i.rst_n) |: i.clear in
  let spec = Pe_util.spec_clear i.clk clr in
  let prev = wire 1 -- "prev" in
  let nrzi_prev = wire 1 -- "nrzi_prev" in
  let ones = wire 3 -- "ones" in
  let os_cnt = wire 4 -- "os_cnt" in
  let os_ones = wire 4 -- "os_ones" in
  let man_phase = wire 1 -- "man_phase" in
  let man_first = wire 1 -- "man_first" in
  let maj_hold = wire 1 -- "maj_hold" in
  let man_hold = wire 1 -- "man_hold" in
  let n = osr_n i.osr_cfg in
  let sample = i.sample_en in
  let os_done = (os_cnt +:. 1) >=: n in
  let os_sum = os_ones +: uresize i.pin_sample 4 in
  prev <== reg spec ~enable:vdd (mux2 sample i.pin_sample prev);
  nrzi_prev <== reg spec ~enable:vdd (mux2 sample i.pin_sample nrzi_prev);
  ones <== reg spec ~enable:vdd (mux2 sample (ones_next i.pin_sample ones) ones);
  os_cnt <== reg spec ~enable:vdd (mux2 sample (mux2 os_done (zero 4) (os_cnt +:. 1)) os_cnt);
  os_ones
  <== reg spec ~enable:vdd (mux2 sample (mux2 os_done (zero 4) os_sum) os_ones);
  maj_hold
  <== reg spec ~enable:vdd
        (mux2 (sample &: os_done) (os_sum >: uresize (srl n 1) 4) maj_hold);
  man_phase <== reg spec ~enable:vdd (mux2 sample (~:man_phase) man_phase);
  man_first
  <== reg spec ~enable:vdd (mux2 (sample &: ~:man_phase) i.pin_sample man_first);
  man_hold
  <== reg spec ~enable:vdd (mux2 (sample &: man_phase) man_first man_hold);
  let rise = sample &: i.pin_sample &: ~:prev in
  let fall = sample &: ~:(i.pin_sample) &: prev in
  { O.rise
  ; fall
  ; any_edge = rise |: fall
  ; nrzi_bit = i.pin_sample ==: nrzi_prev
  ; stuff_err = (ones >=:. 6) &: i.pin_sample
  ; man_bit = man_hold
  ; maj_bit = maj_hold
  ; ones_run = ones
  }

let hierarchical scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"pe_edge_sync" create i
