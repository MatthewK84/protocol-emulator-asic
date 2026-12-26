(* Drive pe_lane through every ISA opcode. *)

open Hardcaml
open Signal

let enc op payload = (op lsl 11) lor payload

let boot sim =
let i : _ Pe_lane.I.t = Cyclesim.inputs sim in
  i.rst_n := Bits.gnd;
  i.eng_reset := Bits.gnd;
  i.run_en := Bits.gnd;
  i.start := Bits.gnd;
  i.halt_req := Bits.gnd;
  i.instr := Bits.zero 16;
  i.pin_in := Bits.zero 4;
  i.tx_empty := Bits.vdd;
  i.tx_full := Bits.gnd;
  i.tx_rdata := Bits.zero 8;
  i.rx_empty := Bits.vdd;
  i.rx_full := Bits.gnd;
  i.tx_level := Bits.zero 3;
  i.rx_level := Bits.zero 3;
  i.trig_in := Bits.zero 4;
  i.cycle_cnt := Bits.of_int ~width:16 7;
  i.crc_poly := Bits.of_int ~width:32 0x8005;
  i.crc_init := Bits.of_int ~width:32 0xFFFF;
  i.crc_xor := Bits.zero 32;
  i.crc_width := Bits.of_int ~width:6 16;
  i.crc_refin := Bits.gnd;
  i.crc_refout := Bits.gnd;
  i.edge_cfg := Bits.zero 8;
  i.cfg_we := Bits.gnd;
  i.cfg_idx := Bits.zero 3;
  i.cfg_data := Bits.zero 8;
  Cyclesim.cycle sim;
  i.rst_n := Bits.vdd;
  i.start := Bits.vdd;
  Cyclesim.cycle sim;
  i.start := Bits.gnd;
  i.run_en := Bits.vdd

let run_one instr =
let module Sim = Cyclesim.With_interface (Pe_lane.I) (Pe_lane.O) in
let sim = Sim.create (Pe_lane.create ~reset_pc:0 (Scope.create ())) in
  boot sim;
let i : _ Pe_lane.I.t = Cyclesim.inputs sim in
let o : _ Pe_lane.O.t = Cyclesim.outputs sim in
  i.instr := Bits.of_int ~width:16 instr;
  Cyclesim.cycle sim;
  Bits.to_int !(o.pc), Bits.to_int !(o.halted), Bits.to_int !(o.fault),
  Bits.to_int !(o.pin_out)

let show name instr =
let pc, halted, fault, pin_out = run_one instr in
  Printf.printf "%s pc=%d halt=%d fault=%d pout=%x\n" name pc halted fault pin_out

let show_a () =
  show "NOP" (enc Pe_isa.op_nop 0);
  show "SET" (enc Pe_isa.op_set 0x100);
  show "OUT" (enc Pe_isa.op_out 0x000);
  show "OE" (enc Pe_isa.op_oe 0x100);
  show "IN" (enc Pe_isa.op_in 0x000);
  show "WAIT" (enc Pe_isa.op_wait 0x000);
  show "DELAY" (enc Pe_isa.op_delay 0x001);
  show "LDI" (enc Pe_isa.op_ldi 0x05A);
  show "MOV" (enc Pe_isa.op_mov 0x000);
  show "ALU" (enc Pe_isa.op_alu 0x000)

let show_b () =
  show "JMP" (enc Pe_isa.op_jmp 0x00C);
  show "DJNZ" (enc Pe_isa.op_djnz 0x00C);
  show "FIFO" (enc Pe_isa.op_fifo 0x000);
  show "TRIG" (enc Pe_isa.op_trig 0x000);
  show "CRC" (enc Pe_isa.op_crc 0x000);
  show "TSCAP" (enc Pe_isa.op_tscap 0);
  show "SYNC" (enc Pe_isa.op_sync 0);
  show "CFG" (enc Pe_isa.op_cfg 0x101);
  show "GET" (enc Pe_isa.op_get 0);
  show "HALT" (enc Pe_isa.op_halt 0);
  show "ILL" (enc 0x14 0)

let%expect_test "lane executes every opcode" =
  show_a ();
  show_b ();
  [%expect
    {|
    NOP pc=1 halt=0 fault=0 pout=0
    SET pc=1 halt=0 fault=0 pout=1
    OUT pc=1 halt=0 fault=0 pout=0
    OE pc=1 halt=0 fault=0 pout=0
    IN pc=1 halt=0 fault=0 pout=0
    WAIT pc=1 halt=0 fault=0 pout=0
    DELAY pc=1 halt=0 fault=0 pout=0
    LDI pc=1 halt=0 fault=0 pout=0
    MOV pc=1 halt=0 fault=0 pout=0
    ALU pc=1 halt=0 fault=0 pout=0
    JMP pc=12 halt=0 fault=0 pout=0
    DJNZ pc=12 halt=0 fault=0 pout=0
    FIFO pc=1 halt=0 fault=0 pout=0
    TRIG pc=1 halt=0 fault=0 pout=0
    CRC pc=1 halt=0 fault=0 pout=0
    TSCAP pc=1 halt=0 fault=0 pout=0
    SYNC pc=1 halt=0 fault=0 pout=0
    CFG pc=1 halt=0 fault=0 pout=0
    GET pc=1 halt=0 fault=0 pout=0
    HALT pc=0 halt=1 fault=0 pout=0
    ILL pc=0 halt=1 fault=1 pout=0
    |}]
