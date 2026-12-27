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

(* 802.3 / USB helpers advance once per strobe, so idle clocks between
   strobes must not change the decoded bits. *)
let strobe sim (i : _ Pe_edge_sync.I.t) (o : _ Pe_edge_sync.O.t) ~man level =
  i.bit_man := (if man then Bits.vdd else Bits.gnd);
  i.bit_pin := (if level = 1 then Bits.vdd else Bits.gnd);
  i.bit_strobe := Bits.gnd;
  for _ = 1 to 21 do Cyclesim.cycle sim done;
  i.bit_strobe := Bits.vdd;
  Cyclesim.cycle_check sim;
  Cyclesim.cycle_before_clock_edge sim;
  let nrzi = Bits.to_int !(o.nrzi_bit) in
  let man_bit = Bits.to_int !(o.man_bit) in
  let viol = Bits.to_int !(o.man_viol) in
  Cyclesim.cycle_at_clock_edge sim;
  Cyclesim.cycle_after_clock_edge sim;
  i.bit_strobe := Bits.gnd;
  Cyclesim.cycle sim;
  nrzi, man_bit, viol, Bits.to_int !(o.stuff_drop), Bits.to_int !(o.stuff_err)

let edge_sim () =
  let module Sim = Cyclesim.With_interface (Pe_edge_sync.I) (Pe_edge_sync.O) in
  let sim = Sim.create (Pe_edge_sync.create (Scope.create ())) in
  let i = Cyclesim.inputs sim in
  i.rst_n := Bits.gnd;
  Cyclesim.cycle sim;
  i.rst_n := Bits.vdd;
  sim, i, Cyclesim.outputs sim

let%expect_test "nrzi and stuffing advance once per strobe" =
  let sim, i, o = edge_sim () in
  Stdlib.List.iter
    (fun level ->
      let nrzi, _, _, drop, err = strobe sim i o ~man:false level in
      Printf.printf "%d%d%d " nrzi drop err)
    [ 1; 0; 0; 0; 0; 0; 0; 0; 1; 1; 1; 1; 1; 1; 1; 1 ];
  [%expect {| 000 000 100 100 100 100 100 100 010 100 100 100 100 100 100 111 |}]

let%expect_test "manchester second half is the data bit" =
  let sim, i, o = edge_sim () in
  Stdlib.List.iter
    (fun level ->
      let _, bit, viol, _, _ = strobe sim i o ~man:true level in
      Printf.printf "%d%d " bit viol)
    [ 0; 1; 1; 0; 1; 1 ];
  [%expect {| 00 10 10 00 10 11 |}]
