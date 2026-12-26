open Hardcaml
open Signal

module Waveform = Hardcaml_waveterm.Waveform

let%expect_test "pe_core reset waveform" =
let module Sim = Cyclesim.With_interface (Pe_core.I) (Pe_core.O) in
let sim = Sim.create (Pe_core.create (Scope.create ())) in
let waves, sim = Waveform.create sim in
let i : _ Pe_core.I.t = Cyclesim.inputs sim in
let o : _ Pe_core.O.t = Cyclesim.outputs sim in
  i.clk := Bits.gnd;
  i.rst_n := Bits.gnd;
  i.ena := Bits.vdd;
  i.ui_sync := Bits.of_int ~width:8 0x02;
  i.uio_sync := Bits.zero 8;
  Cyclesim.cycle sim;
  i.rst_n := Bits.vdd;
  for _ = 1 to 4 do
    Cyclesim.cycle sim
  done;
  Printf.printf "uo=%02x oe=%02x\n" (Bits.to_int !(o.uo_out)) (Bits.to_int !(o.uio_oe));
  Waveform.print ~display_width:70 ~wave_width:1 waves;
  [%expect
    {|
    uo=0e oe=00
    ┌Signals────────┐┌Waves──────────────────────────────────────────────┐
    │clk            ││┌─┐ ┌─┐ ┌─┐ ┌─┐ ┌─┐ ┌─┐ ┌─┐ ┌─┐ ┌─┐ ┌─┐ ┌─┐ ┌─┐ ┌─┐│
    │               ││  └─┘ └─┘ └─┘ └─┘ └─┘ └─┘ └─┘ └─┘ └─┘ └─┘ └─┘ └─┘ └│
    │ena            ││────────────────────                               │
    │               ││                                                   │
    │rst_n          ││    ┌───────────────                               │
    │               ││────┘                                              │
    │               ││────────────────────                               │
    │ui_sync        ││ 02                                                │
    │               ││────────────────────                               │
    │               ││────────────────────                               │
    │uio_sync       ││ 00                                                │
    │               ││────────────────────                               │
    │               ││────────────────────                               │
    │uio_oe         ││ 00                                                │
    │               ││────────────────────                               │
    │               ││────────────────────                               │
    │uio_out        ││ 00                                                │
    │               ││────────────────────                               │
    └───────────────┘└───────────────────────────────────────────────────┘
    |}]
