open Hardcaml
open Signal

let%expect_test "regfile sim creates" =
let module Sim = Cyclesim.With_interface (Pe_regfile.I) (Pe_regfile.O) in
let sim = Sim.create (Pe_regfile.create (Scope.create ())) in
let i : _ Pe_regfile.I.t = Cyclesim.inputs sim in
let o : _ Pe_regfile.O.t = Cyclesim.outputs sim in
  i.clk := Bits.gnd;
  i.rst_n := Bits.gnd;
  i.we := Bits.gnd;
  i.waddr := Bits.zero 3;
  i.wdata := Bits.zero 8;
  i.raddr := Bits.zero 3;
  i.raddr2 := Bits.zero 3;
  Cyclesim.cycle sim;
  i.rst_n := Bits.vdd;
  i.we := Bits.vdd;
  i.wdata := Bits.of_int ~width:8 0x5A;
  Cyclesim.cycle sim;
  Printf.printf "acc=%02x\n" (Bits.to_int !(o.acc));
  [%expect {| acc=5a |}]
