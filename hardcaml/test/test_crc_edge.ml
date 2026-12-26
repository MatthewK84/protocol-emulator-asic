open Hardcaml
open Signal

let%expect_test "crc init step read path" =
let module Sim = Cyclesim.With_interface (Pe_crc.I) (Pe_crc.O) in
let sim = Sim.create (Pe_crc.create (Scope.create ())) in
let i = Cyclesim.inputs sim in
let o = Cyclesim.outputs sim in
  i.rst_n := Bits.gnd;
  Cyclesim.cycle sim;
  i.rst_n := Bits.vdd;
  i.poly := Bits.of_int ~width:32 0x8005;
  i.init_val := Bits.of_int ~width:32 0xFFFF;
  i.xorout := Bits.zero 32;
  i.width := Bits.of_int ~width:6 16;
  i.refin := Bits.gnd;
  i.refout := Bits.gnd;
  i.init_pulse := Bits.vdd;
  Cyclesim.cycle sim;
  i.init_pulse := Bits.gnd;
  Printf.printf "init raw=%04x out=%04x\n" (Bits.to_int !(o.crc_raw)) (Bits.to_int !(o.crc_out));
  i.step_pulse := Bits.vdd;
  i.step_bit := Bits.vdd;
  Cyclesim.cycle sim;
  i.step_pulse := Bits.gnd;
  Printf.printf "step raw=%04x out=%04x\n" (Bits.to_int !(o.crc_raw)) (Bits.to_int !(o.crc_out));
  [%expect
    {|
    init raw=ffff out=ffff
    step raw=fffe out=fffe
    |}]

let%expect_test "edge rise fall nrzi" =
let module Sim = Cyclesim.With_interface (Pe_edge_sync.I) (Pe_edge_sync.O) in
let sim = Sim.create (Pe_edge_sync.create (Scope.create ())) in
let i = Cyclesim.inputs sim in
let o = Cyclesim.outputs sim in
  i.rst_n := Bits.gnd;
  Cyclesim.cycle sim;
  i.rst_n := Bits.vdd;
  i.clear := Bits.gnd;
  i.osr_cfg := Bits.zero 3;
  i.sample_en := Bits.vdd;
  i.pin_sample := Bits.gnd;
  Cyclesim.cycle sim;
  i.pin_sample := Bits.vdd;
  Cyclesim.cycle sim;
  Printf.printf "ones_hi=%d nrzi=%d\n" (Bits.to_int !(o.ones_run))
    (Bits.to_int !(o.nrzi_bit));
  i.pin_sample := Bits.gnd;
  Cyclesim.cycle sim;
  Printf.printf "ones_lo=%d\n" (Bits.to_int !(o.ones_run));
  [%expect
    {|
    ones_hi=1 nrzi=1
    ones_lo=0
    |}]
