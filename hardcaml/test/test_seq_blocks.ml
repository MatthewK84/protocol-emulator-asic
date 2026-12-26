open Hardcaml
open Signal

let fifo_sim () =
let module Sim = Cyclesim.With_interface (Pe_fifo.I) (Pe_fifo.O) in
  Sim.create (Pe_fifo.create (Scope.create ()))

let fifo_reset sim =
let i : _ Pe_fifo.I.t = Cyclesim.inputs sim in
  i.rst_n := Bits.gnd;
  Cyclesim.cycle sim;
  i.rst_n := Bits.vdd

let%expect_test "fifo push pop full empty" =
let sim = fifo_sim () in
let i : _ Pe_fifo.I.t = Cyclesim.inputs sim in
let o : _ Pe_fifo.O.t = Cyclesim.outputs sim in
  fifo_reset sim;
  i.push := Bits.vdd;
  for n = 1 to 5 do
    i.din := Bits.of_int ~width:8 (0xA0 + n);
    Cyclesim.cycle sim;
    Printf.printf "push%d level=%d full=%d dout=%02x\n" n (Bits.to_int !(o.level))
      (Bits.to_int !(o.full)) (Bits.to_int !(o.dout))
  done;
  i.push := Bits.gnd;
  i.pop := Bits.vdd;
  for n = 1 to 5 do
    Cyclesim.cycle sim;
    Printf.printf "pop%d level=%d empty=%d dout=%02x\n" n (Bits.to_int !(o.level))
      (Bits.to_int !(o.empty)) (Bits.to_int !(o.dout))
  done;
  [%expect
    {|
    push1 level=1 full=0 dout=a1
    push2 level=2 full=0 dout=a1
    push3 level=3 full=0 dout=a1
    push4 level=4 full=1 dout=a1
    push5 level=4 full=1 dout=a1
    pop1 level=3 empty=0 dout=a2
    pop2 level=2 empty=0 dout=a3
    pop3 level=1 empty=0 dout=a4
    pop4 level=0 empty=1 dout=a1
    pop5 level=0 empty=1 dout=a1
    |}]

let%expect_test "watchdog load tick expire" =
let module Sim = Cyclesim.With_interface (Pe_watchdog.I) (Pe_watchdog.O) in
let sim = Sim.create (Pe_watchdog.create (Scope.create ())) in
let i : _ Pe_watchdog.I.t = Cyclesim.inputs sim in
let o : _ Pe_watchdog.O.t = Cyclesim.outputs sim in
  i.rst_n := Bits.gnd;
  Cyclesim.cycle sim;
  i.rst_n := Bits.vdd;
  i.load := Bits.vdd;
  i.load_val := Bits.of_int ~width:16 3;
  Cyclesim.cycle sim;
  i.load := Bits.gnd;
  i.tick := Bits.vdd;
  for n = 1 to 4 do
    Cyclesim.cycle sim;
    Printf.printf "t%d remain=%d exp=%d\n" n (Bits.to_int !(o.remain))
      (Bits.to_int !(o.expired))
  done;
  [%expect
    {|
    t1 remain=2 exp=0
    t2 remain=1 exp=0
    t3 remain=0 exp=1
    t4 remain=0 exp=1
    |}]

let%expect_test "trig set hold clear ext" =
let module Sim = Cyclesim.With_interface (Pe_trig.I) (Pe_trig.O) in
let sim = Sim.create (Pe_trig.create (Scope.create ())) in
let i : _ Pe_trig.I.t = Cyclesim.inputs sim in
let o : _ Pe_trig.O.t = Cyclesim.outputs sim in
  i.rst_n := Bits.gnd;
  Cyclesim.cycle sim;
  i.rst_n := Bits.vdd;
  i.set0 := Bits.of_int ~width:4 0b0011;
  Cyclesim.cycle sim;
  i.set0 := Bits.zero 4;
  Cyclesim.cycle sim;
  Printf.printf "held=%x any=%d\n" (Bits.to_int !(o.trig)) (Bits.to_int !(o.any_trig));
  i.ext_trig := Bits.vdd;
  Cyclesim.cycle sim;
  i.clr1 := Bits.of_int ~width:4 0b0001;
  Cyclesim.cycle sim;
  Printf.printf "after=%x\n" (Bits.to_int !(o.trig));
  [%expect
    {|
    held=3 any=1
    after=2
    |}]
