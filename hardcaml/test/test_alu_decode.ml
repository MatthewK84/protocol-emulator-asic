open Hardcaml
open Signal

let%expect_test "decode every legal opcode and illegal flag" =
let module Sim = Cyclesim.With_interface (Pe_decode.I) (Pe_decode.O) in
let sim = Sim.create (Pe_decode.create (Scope.create ())) in
let i = Cyclesim.inputs sim in
let o = Cyclesim.outputs sim in
  for op = 0 to 0x13 do
    i.instr := Bits.of_int ~width:16 ((op lsl 11) lor 0x15A);
    Cyclesim.cycle sim;
    let illegal = Bits.to_int !(o.illegal) in
    let opcode = Bits.to_int !(o.opcode) in
    Printf.printf "op=%02x opcode=%02x illegal=%d rrr=%d\n" op opcode illegal
      (Bits.to_int !(o.f_rrr))
  done;
  i.instr := Bits.of_int ~width:16 (0x14 lsl 11);
  Cyclesim.cycle sim;
  Printf.printf "illegal14=%d\n" (Bits.to_int !(o.illegal));
  [%expect
    {|
    op=00 opcode=00 illegal=0 rrr=1
    op=01 opcode=01 illegal=0 rrr=1
    op=02 opcode=02 illegal=0 rrr=1
    op=03 opcode=03 illegal=0 rrr=1
    op=04 opcode=04 illegal=0 rrr=1
    op=05 opcode=05 illegal=0 rrr=1
    op=06 opcode=06 illegal=0 rrr=1
    op=07 opcode=07 illegal=0 rrr=1
    op=08 opcode=08 illegal=0 rrr=1
    op=09 opcode=09 illegal=0 rrr=1
    op=0a opcode=0a illegal=0 rrr=1
    op=0b opcode=0b illegal=0 rrr=1
    op=0c opcode=0c illegal=0 rrr=1
    op=0d opcode=0d illegal=0 rrr=1
    op=0e opcode=0e illegal=0 rrr=1
    op=0f opcode=0f illegal=0 rrr=1
    op=10 opcode=10 illegal=0 rrr=1
    op=11 opcode=11 illegal=0 rrr=1
    op=12 opcode=12 illegal=0 rrr=1
    op=13 opcode=13 illegal=0 rrr=1
    illegal14=1
    |}]

let alu op a y imm5 =
let module Sim = Cyclesim.With_interface (Pe_alu.I) (Pe_alu.O) in
let sim = Sim.create (Pe_alu.create (Scope.create ())) in
let i = Cyclesim.inputs sim in
let o = Cyclesim.outputs sim in
  i.op := Bits.of_int ~width:3 op;
  i.a := Bits.of_int ~width:8 a;
  i.y := Bits.of_int ~width:8 y;
  i.imm5 := Bits.of_int ~width:5 imm5;
  Cyclesim.cycle sim;
  Bits.to_int !(o.result)

let%expect_test "alu ops including shift-0 as 1" =
  Printf.printf "shl0=%02x shl2=%02x shr0=%02x and=%02x or=%02x xor=%02x\n"
    (alu 0 0x81 0 0) (alu 0 0x11 0 2) (alu 1 0x81 0 0) (alu 2 0xF0 0x3C 0)
    (alu 3 0xF0 0x0F 0) (alu 4 0xF0 0x0F 0);
  Printf.printf "add=%02x sub=%02x not=%02x\n" (alu 5 0x10 0 3) (alu 6 0x10 0 3)
    (alu 7 0x0F 0 0);
  [%expect
    {|
    shl0=02 shl2=44 shr0=40 and=30 or=ff xor=ff
    add=13 sub=0d not=f0
    |}]
