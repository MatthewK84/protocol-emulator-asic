(* Next-PC logic matching pe_lane.v combinational npc always. *)

open Hardcaml
open Signal

let npc_stall state pc delay_cnt wait_hit wd_exp fifo_pull tx_empty rx_full
    trig_in trig_id sync_wait_edge es_any =
  let pc1 = pc +:. 1 in
  mux state
    [ pc
    ; pc
    ; mux2 (delay_cnt <=:. 1) pc1 pc
    ; mux2 (wait_hit |: wd_exp) pc1 pc
    ; mux2
        ((fifo_pull &: ~:tx_empty) |: (~:fifo_pull &: ~:rx_full) |: wd_exp)
        pc1 pc
    ; mux2 (Pe_util.pin4 trig_in trig_id |: wd_exp) pc1 pc
    ; mux2 ((~:sync_wait_edge |: es_any) |: wd_exp) pc1 pc
    ; pc
    ]

let npc_exec pc instr opcode illegal delay_n wait_now fifo_ready trig_wait
    sync_edge jmp_take jmp_imm djnz_take djnz_imm =
  let pc1 = pc +:. 1 in
  mux2 (illegal |: ((opcode ==:. Pe_isa.op_delay) &: Pe_lane_comb.delay_illegal instr))
    pc
    (mux2 (opcode ==:. Pe_isa.op_jmp) (mux2 jmp_take jmp_imm pc1)
       (mux2 (opcode ==:. Pe_isa.op_djnz) (mux2 djnz_take djnz_imm pc1)
          (mux2 (opcode ==:. Pe_isa.op_halt) pc
             (mux2 (opcode ==:. Pe_isa.op_delay)
                (mux2 (delay_n <=:. 1) pc1 pc)
                (mux2 (opcode ==:. Pe_isa.op_wait) (mux2 wait_now pc1 pc)
                   (mux2 (opcode ==:. Pe_isa.op_fifo) (mux2 fifo_ready pc1 pc)
                      (mux2 trig_wait pc
                         (mux2 sync_edge pc pc1))))))))

let npc_value active state pc npc_st npc_ex =
  mux2 (~:active) pc
    (mux2 (state ==:. Pe_isa.st_exec) npc_ex
       (mux2 (state ==:. Pe_isa.st_halt) pc npc_st))
