(* Remaining ST_EXEC opcodes and the execute dispatcher. *)

open Hardcaml
open Signal

let step_simple (s : Pe_lane_impl.st) pin_in instr opcode osr =
  let pin_sel = Pe_util.pin4 pin_in (select instr 10 9) in
  { s with
    Pe_lane_impl.pin_out = Pe_lane_step.exec_pin_out opcode instr s.pin_out osr
  ; pin_oe = Pe_lane_step.exec_pin_oe opcode instr s.pin_oe
  ; last_pin = mux2 (opcode ==:. Pe_isa.op_in) pin_sel s.last_pin
  ; pc = s.pc +:. 1
  }

let step_jmp (s : Pe_lane_impl.st) instr acc pin_in tx_empty =
  let take =
    Pe_lane_comb.jmp_take (select instr 10 8) acc
      (Pe_util.pin4 pin_in s.Pe_lane_impl.jmp_pin) s.tmo tx_empty
  in
  { s with pc = mux2 take (select instr 7 0) (s.pc +:. 1) }

let step_djnz (s : Pe_lane_impl.st) instr rf_rdata =
  { s with
    Pe_lane_impl.pc =
      mux2 (rf_rdata <>:. 1) (select instr 7 0) (s.pc +:. 1)
  }

let step_halt (s : Pe_lane_impl.st) =
  { s with Pe_lane_impl.halted = vdd; state = Pe_util.u Pe_isa.st_halt 3 }

let step_tscap (s : Pe_lane_impl.st) cycle_cnt = { s with Pe_lane_impl.ts_cap = cycle_cnt; pc = s.pc +:. 1 }

let dispatch (s : Pe_lane_impl.st) instr opcode pin_in pin_prev osr xreg yreg acc rf_rdata tx_empty
    rx_full cycle_cnt =
  let op = opcode in
  Pe_lane_impl.mux_st op
    [ step_simple s pin_in instr op osr
    ; step_simple s pin_in instr op osr
    ; step_simple s pin_in instr op osr
    ; step_simple s pin_in instr op osr
    ; step_simple s pin_in instr op osr
    ; Pe_lane_exec.step_wait_op s instr pin_in pin_prev
    ; Pe_lane_exec.step_delay_op s instr xreg yreg
    ; step_simple s pin_in instr op osr
    ; step_simple s pin_in instr op osr
    ; step_simple s pin_in instr op osr
    ; step_jmp s instr acc pin_in tx_empty
    ; step_djnz s instr rf_rdata
    ; Pe_lane_exec.step_fifo_op s instr tx_empty rx_full
    ; Pe_lane_exec.step_trig_op s instr
    ; step_simple s pin_in instr op osr
    ; step_tscap s cycle_cnt
    ; Pe_lane_exec.step_sync_op s instr
    ; step_halt s
    ; Pe_lane_exec.step_cfg_op s instr
    ; step_simple s pin_in instr op osr
    ; Pe_lane_exec.fault_halt s
    ; Pe_lane_exec.fault_halt s
    ; Pe_lane_exec.fault_halt s
    ; Pe_lane_exec.fault_halt s
    ; Pe_lane_exec.fault_halt s
    ; Pe_lane_exec.fault_halt s
    ; Pe_lane_exec.fault_halt s
    ; Pe_lane_exec.fault_halt s
    ; Pe_lane_exec.fault_halt s
    ; Pe_lane_exec.fault_halt s
    ; Pe_lane_exec.fault_halt s
    ; Pe_lane_exec.fault_halt s
    ]
