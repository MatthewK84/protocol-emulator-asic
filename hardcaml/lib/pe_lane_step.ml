(* Execute-state opcode effects for one pin engine. *)

open Hardcaml
open Signal

let exec_pin_out opcode instr pin_out osr =
  let pin = select instr 10 9 in
  let bitv = bit instr 8 in
  let set_v = Pe_util.write_bit4 pin_out pin bitv in
  let out_bit = mux2 bitv (bit osr 7) (bit osr 0) in
  let out_v = Pe_util.write_bit4 pin_out pin out_bit in
  let dly_v =
    Pe_util.write_bit4 pin_out (select instr 9 8) (bit instr 7)
  in
  mux2 (opcode ==:. Pe_isa.op_set) set_v
    (mux2 (opcode ==:. Pe_isa.op_out) out_v
       (mux2 ((opcode ==:. Pe_isa.op_delay) &: bit instr 10) dly_v pin_out))

let exec_pin_oe opcode instr pin_oe =
  mux2 (opcode ==:. Pe_isa.op_oe)
    (Pe_util.write_bit4 pin_oe (select instr 10 9) (bit instr 8))
    pin_oe

let exec_pc opcode pc instr jmp_take rf_rdata delay_n wait_now fifo_done =
  let pc1 = pc +:. 1 in
  mux opcode
    [ pc1; pc1; pc1; pc1; pc1
    ; mux2 wait_now pc1 pc
    ; mux2 (delay_n <=:. 1) pc1 pc
    ; pc1; pc1; pc1
    ; mux2 jmp_take (select instr 7 0) pc1
    ; mux2 (rf_rdata <>:. 1) (select instr 7 0) pc1
    ; mux2 fifo_done pc1 pc
    ; mux2 (bit instr 10) pc pc1
    ; pc1; pc1
    ; mux2 (select instr 10 8 ==:. Pe_isa.sync_edge) pc pc1
    ; pc
    ; pc1; pc1
    ; pc; pc; pc; pc; pc; pc; pc; pc; pc; pc; pc; pc
    ]

let fifo_done instr tx_empty rx_full cutthru =
  (bit instr 10 &: ~:tx_empty)
  |: (~:(bit instr 10) &: ~:rx_full)
  |: cutthru
