(* Shared Cyclesim helpers for expect tests. *)

open Hardcaml
open Signal

let clock_cycle sim = Cyclesim.cycle sim

let reset_n inputs =
  inputs := Bits.gnd

let set1 r b = r := if b then Bits.vdd else Bits.gnd

let seti r ~width n = r := Bits.of_int ~width n

let get r = Bits.to_int !r

let bits_of r = !r
