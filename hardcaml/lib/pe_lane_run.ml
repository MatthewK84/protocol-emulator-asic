(* Running-state updates for delay/wait/fifo/trig/sync and execute. *)

open Hardcaml
open Signal

let cfg_apply (s : Pe_lane_impl.st) cfg_we cfg_idx cfg_data =
  let jmp =
    mux2 (cfg_we &: (cfg_idx ==:. Pe_isa.cfg_jmppin)) (select cfg_data 1 0) s.Pe_lane_impl.jmp_pin
  in
  let cut =
    mux2 (cfg_we &: (cfg_idx ==:. Pe_isa.cfg_cutthru)) (bit cfg_data 0) s.cutthru
  in
  { s with jmp_pin = jmp; cutthru = cut }

(* Host cfg_we writes jmp_pin/cutthru, then a same-cycle CFG instruction wins. *)
let cfg_apply_exec (s : Pe_lane_impl.st) cfg_we cfg_idx cfg_data instr in_exec =
  let s1 = cfg_apply s cfg_we cfg_idx cfg_data in
  let opcode = select instr 15 11 in
  let f_rrr = select instr 10 8 in
  let imm = select instr 7 0 in
  let insn_cfg = in_exec &: (opcode ==:. Pe_isa.op_cfg) in
  let jmp =
    mux2 (insn_cfg &: (f_rrr ==:. Pe_isa.cfg_jmppin)) (select imm 1 0) s1.jmp_pin
  in
  let cut =
    mux2 (insn_cfg &: (f_rrr ==:. Pe_isa.cfg_cutthru)) (bit imm 0) s1.cutthru
  in
  { s1 with jmp_pin = jmp; cutthru = cut }

let hold_halt (s : Pe_lane_impl.st) = { s with halted = vdd; state = Pe_util.u Pe_isa.st_halt 3 }

let start_run (s : Pe_lane_impl.st) = { s with halted = gnd; state = Pe_util.u Pe_isa.st_exec 3 }

let step_delay (s : Pe_lane_impl.st) =
  let st, pc, dc = Pe_lane_seq.next_delay s.Pe_lane_impl.state s.pc s.delay_cnt in
  { s with state = st; pc; delay_cnt = dc }

let step_wait (s : Pe_lane_impl.st) wait_hit wd_exp =
  let st, pc = Pe_lane_seq.next_wait wait_hit wd_exp s.Pe_lane_impl.pc s.state in
  let tmo = Pe_lane_seq.tmo_on_stall wait_hit wd_exp s.tmo in
  { s with state = st; pc; tmo }

let step_fifo (s : Pe_lane_impl.st) tx_empty rx_full wd_exp =
  let st, pc =
    Pe_lane_seq.next_fifo s.Pe_lane_impl.fifo_pull tx_empty rx_full wd_exp s.pc s.state
  in
  let ready =
    (s.fifo_pull &: ~:tx_empty) |: (~:(s.fifo_pull) &: ~:rx_full)
  in
  { s with state = st; pc; tmo = Pe_lane_seq.tmo_on_stall ready wd_exp s.tmo }

let step_trig (s : Pe_lane_impl.st) trig_in wd_exp =
  let hit = Pe_util.pin4 trig_in s.Pe_lane_impl.trig_id in
  let st, pc = Pe_lane_seq.next_trig hit wd_exp s.pc s.state in
  { s with state = st; pc; tmo = Pe_lane_seq.tmo_on_stall hit wd_exp s.tmo }

let step_sync (s : Pe_lane_impl.st) es_any wd_exp =
  let hit = ~:(s.Pe_lane_impl.sync_wait) |: es_any in
  let st, pc = Pe_lane_seq.next_sync s.sync_wait es_any wd_exp s.pc s.state in
  { s with state = st; pc; tmo = Pe_lane_seq.tmo_on_stall hit wd_exp s.tmo }
