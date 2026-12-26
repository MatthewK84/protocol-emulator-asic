(* ST_EXEC opcode updates. Illegal DELAY mode and opcode > GET fault. *)

open Hardcaml
open Signal

let fault_halt (s : Pe_lane_impl.st) =
  { s with Pe_lane_impl.fault = vdd; halted = vdd; state = Pe_util.u Pe_isa.st_halt 3 }

let step_wait_op (s : Pe_lane_impl.st) instr pin_in pin_prev =
  let hit = Pe_lane_comb.wait_hit_imm instr pin_in pin_prev in
  let s1 =
    { s with
      Pe_lane_impl.wait_mode = select instr 10 9
    ; wait_pin = select instr 8 7
    ; wait_pol = bit instr 6
    ; tmo = gnd
    }
  in
  Pe_lane_impl.mux2_st hit
    { s1 with pc = s.pc +:. 1 }
    { s1 with state = Pe_util.u Pe_isa.st_wait 3 }

let step_delay_op (s : Pe_lane_impl.st) instr xreg yreg =
  let n = Pe_lane_comb.delay_value (select instr 10 0) xreg yreg in
  let s1 =
    { s with
      Pe_lane_impl.pin_out =
        Pe_lane_step.exec_pin_out (Pe_util.u Pe_isa.op_delay 5) instr s.pin_out
          (zero 8)
    }
  in
  Pe_lane_impl.mux2_st (n <=:. 1) { s1 with pc = s.pc +:. 1 }
    { s1 with delay_cnt = n -:. 1; state = Pe_util.u Pe_isa.st_delay 3 }

let step_fifo_op (s : Pe_lane_impl.st) instr tx_empty rx_full =
  let pull = bit instr 10 in
  let s1 = { s with Pe_lane_impl.fifo_pull = pull } in
  let imm = (pull &: ~:tx_empty) |: (~:pull &: ~:rx_full) in
  Pe_lane_impl.mux2_st imm { s1 with pc = s.pc +:. 1; tmo = gnd }
    (Pe_lane_impl.mux2_st s.cutthru { s1 with pc = s.pc +:. 1; tmo = vdd }
       { s1 with state = Pe_util.u Pe_isa.st_fifo 3 })

let step_trig_op (s : Pe_lane_impl.st) instr =
  Pe_lane_impl.mux2_st (bit instr 10)
    { s with Pe_lane_impl.trig_id = select instr 9 8; state = Pe_util.u Pe_isa.st_trig 3 }
    { s with pc = s.pc +:. 1 }

let step_sync_op (s : Pe_lane_impl.st) instr =
  let mode = select instr 10 8 in
  let s1 = { s with Pe_lane_impl.sync_pin = select instr 1 0 } in
  Pe_lane_impl.mux2_st (mode ==:. Pe_isa.sync_edge)
    { s1 with sync_wait = vdd; state = Pe_util.u Pe_isa.st_sync 3 }
    { s1 with pc = s.pc +:. 1 }

let step_cfg_op (s : Pe_lane_impl.st) instr =
  let idx = select instr 10 8 in
  let imm = select instr 7 0 in
  let s1 =
    { s with
      Pe_lane_impl.jmp_pin =
        mux2 (idx ==:. Pe_isa.cfg_jmppin) (select imm 1 0) s.jmp_pin
    ; cutthru = mux2 (idx ==:. Pe_isa.cfg_cutthru) (bit imm 0) s.cutthru
    ; pc = s.pc +:. 1
    }
  in
  s1
