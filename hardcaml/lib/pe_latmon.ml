(* Frame-latency monitor. Start/stop are single-cycle pulses. *)

open Hardcaml
open Signal

module I = struct
  type 'a t =
    { clk : 'a
    ; rst_n : 'a
    ; start : 'a
    ; stop : 'a
    ; fifo_stall : 'a
    }
  [@@deriving sexp_of, hardcaml]
end

module O = struct
  type 'a t =
    { last : 'a [@bits 16]
    ; min_lat : 'a [@bits 16]
    ; max_lat : 'a [@bits 16]
    ; frames : 'a [@bits 16]
    ; stall_cycles : 'a [@bits 16]
    ; busy : 'a
    ; jitter : 'a
    }
  [@@deriving sexp_of, hardcaml]
end

let sat_inc v = mux2 (v ==:. 0xFFFF) v (v +:. 1)

let min_next frames sample min_lat =
  mux2 ((frames ==:. 0) |: (sample <: min_lat)) sample min_lat

let max_next frames sample max_lat =
  mux2 ((frames ==:. 0) |: (sample >: max_lat)) sample max_lat

let create _scope (i : _ I.t) : _ O.t =
  let spec = Pe_util.spec i.clk i.rst_n in
  let spec_min = Pe_util.spec_clear_to i.clk (~:(i.rst_n)) (ones 16) in
  let active = wire 1 in
  let cnt = wire 16 in
  let last = wire 16 in
  let min_lat = wire 16 in
  let max_lat = wire 16 in
  let frames = wire 16 in
  let stall_cycles = wire 16 in
  let sample = sat_inc cnt in
  let start_only = ~:active &: i.start &: ~:(i.stop) in
  let start_stop = ~:active &: i.start &: i.stop in
  let active_stop = active &: i.stop in
  let frames_inc = mux2 (frames <>:. 0xFFFF) (frames +:. 1) frames in
  stall_cycles
  <== reg spec ~enable:vdd
        (mux2 (i.fifo_stall &: (stall_cycles <>:. 0xFFFF)) (stall_cycles +:. 1)
           stall_cycles);
  active <== reg spec ~enable:vdd (mux2 start_only vdd (mux2 (start_stop |: active_stop) gnd active));
  cnt <== reg spec ~enable:vdd (mux2 start_only (zero 16) (mux2 (active &: ~:(i.stop) &: (cnt <>:. 0xFFFF)) (cnt +:. 1) cnt));
  last
  <== reg spec ~enable:vdd
        (mux2 start_stop (zero 16) (mux2 active_stop sample last));
  min_lat
  <== reg spec_min ~enable:vdd
        (mux2 start_stop
           (mux2 ((frames ==:. 0) |: (min_lat <>:. 0)) (zero 16) min_lat)
           (mux2 active_stop (min_next frames sample min_lat) min_lat));
  max_lat
  <== reg spec ~enable:vdd
        (mux2 start_stop (mux2 (frames ==:. 0) (zero 16) max_lat)
           (mux2 active_stop (max_next frames sample max_lat) max_lat));
  frames
  <== reg spec ~enable:vdd (mux2 (start_stop |: active_stop) frames_inc frames);
  { O.last
  ; min_lat
  ; max_lat
  ; frames
  ; stall_cycles
  ; busy = active
  ; jitter = (frames >=:. 2) &: (min_lat <>: max_lat)
  }

let hierarchical scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"pe_latmon" create i
