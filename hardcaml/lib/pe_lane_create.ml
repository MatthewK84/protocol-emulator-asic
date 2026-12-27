(* Top-level pe_lane create: decode, submodules, npc, writeback, registers. *)

open Hardcaml
open Signal

let next_run i s dec rf wd es =
  let opcode = dec.Pe_decode.O.opcode in
  let delay_bad =
    (opcode ==:. Pe_isa.op_delay) &: Pe_lane_comb.delay_illegal i.Pe_lane_intf.I.instr
  in
  let wait_hit =
    Pe_lane_comb.wait_hit_st s.Pe_lane_impl.wait_mode s.wait_pin s.wait_pol i.pin_in
      s.pin_prev
  in
  let exec =
    Pe_lane_impl.mux2_st (dec.illegal |: delay_bad) (Pe_lane_exec.fault_halt s)
      (Pe_lane_exec2.dispatch s i.instr opcode i.pin_in s.pin_prev rf.Pe_regfile.O.osr
         rf.xreg rf.yreg rf.acc rf.rdata i.tx_empty i.rx_full i.cycle_cnt)
  in
  Pe_lane_impl.mux_st s.state
    [ s
    ; exec
    ; Pe_lane_run.step_delay s
    ; Pe_lane_run.step_wait s wait_hit wd.Pe_watchdog.O.expired
    ; Pe_lane_run.step_fifo s i.tx_empty i.rx_full wd.expired
    ; Pe_lane_run.step_trig s i.trig_in wd.expired
    ; Pe_lane_run.step_sync s es.Pe_edge_sync.O.any_edge wd.expired
    ; s
    ]

let next_ctrl i s nrun =
  (* Match src/pe_lane.v: host cfg_we updates jmp_pin/cutthru even while running.
     A CFG instruction in the same cycle still wins, as the later NBA does. *)
  let running =
    (~:(s.Pe_lane_impl.halted)) &: i.Pe_lane_intf.I.run_en &: ~:(i.halt_req) &: ~:(i.start)
  in
  let s1 = Pe_lane_run.cfg_apply s i.cfg_we i.cfg_idx i.cfg_data in
  let in_exec = running &: (s.Pe_lane_impl.state ==:. Pe_isa.st_exec) in
  let nrun_cfg =
    Pe_lane_run.cfg_apply_exec nrun i.cfg_we i.cfg_idx i.cfg_data i.instr in_exec
  in
  let after =
    Pe_lane_impl.mux2_st i.halt_req (Pe_lane_run.hold_halt s1)
      (Pe_lane_impl.mux2_st i.start (Pe_lane_run.start_run s1)
         (Pe_lane_impl.mux2_st running nrun_cfg s1))
  in
  { after with pin_prev = i.pin_in }

let exec_pulses i s dec rf =
  let op = dec.Pe_decode.O.opcode in
  let wait_miss = ~:(Pe_lane_comb.wait_hit_imm i.Pe_lane_intf.I.instr i.pin_in s.Pe_lane_impl.pin_prev) in
  let fifo_stall =
    ~:(Pe_lane_step.fifo_done i.instr i.tx_empty i.rx_full s.cutthru)
  in
  Pe_lane_pulse.mux2_p (op ==:. Pe_isa.op_fifo)
    (Pe_lane_pulse.mux2_p fifo_stall Pe_lane_pulse.load_wd
       (Pe_lane_pulse.fifo_pulses (bit i.instr 10) i.tx_empty i.rx_full rf.Pe_regfile.O.isr))
    (Pe_lane_pulse.mux2_p (op ==:. Pe_isa.op_trig)
       (Pe_lane_pulse.mux2_p (bit i.instr 10) Pe_lane_pulse.load_wd
          (Pe_lane_pulse.trig_pulses i.instr))
       (Pe_lane_pulse.mux2_p (op ==:. Pe_isa.op_crc)
          (Pe_lane_pulse.crc_pulses i.instr rf.acc i.pin_in)
          (Pe_lane_pulse.mux2_p ((op ==:. Pe_isa.op_wait) &: wait_miss) Pe_lane_pulse.load_wd
             (Pe_lane_pulse.mux2_p
                ((op ==:. Pe_isa.op_sync) &: (dec.f_rrr ==:. Pe_isa.sync_edge))
                Pe_lane_pulse.load_wd
                (Pe_lane_pulse.mux2_p
                   ((op ==:. Pe_isa.op_sync) &: (dec.f_rrr ==:. Pe_isa.sync_rst))
                   { Pe_lane_pulse.p0 with edge_clear = vdd }
                   Pe_lane_pulse.p0)))))

let pulses i s dec rf act =
  let st = s.Pe_lane_impl.state in
  let stall =
    (st ==:. Pe_isa.st_wait) |: (st ==:. Pe_isa.st_fifo) |: (st ==:. Pe_isa.st_trig)
    |: (st ==:. Pe_isa.st_sync)
  in
  let fifo_st =
    Pe_lane_pulse.fifo_pulses s.fifo_pull i.Pe_lane_intf.I.tx_empty i.rx_full rf.Pe_regfile.O.isr
  in
  let p =
    Pe_lane_pulse.mux2_p (st ==:. Pe_isa.st_fifo) fifo_st
      (Pe_lane_pulse.mux2_p (st ==:. Pe_isa.st_exec) (exec_pulses i s dec rf)
         Pe_lane_pulse.p0)
  in
  let p = Pe_lane_pulse.mux2_p stall { p with wd_tick = vdd } p in
  Pe_lane_pulse.mux2_p act p Pe_lane_pulse.p0

let reg_st spec ~reset_pc s =
  let r w d = reg spec ~enable:vdd d in
  { Pe_lane_impl.state = r 3 s.Pe_lane_impl.state
  ; pc = reg (Pe_util.spec_clear_to (Reg_spec.clock spec) (Reg_spec.clear spec) reset_pc) ~enable:vdd s.pc
  ; pin_out = r 4 s.pin_out
  ; pin_oe = r 4 s.pin_oe
  ; pin_prev = r 4 s.pin_prev
  ; jmp_pin = r 2 s.jmp_pin
  ; delay_cnt = r 16 s.delay_cnt
  ; fifo_pull = r 1 s.fifo_pull
  ; wait_mode = r 2 s.wait_mode
  ; wait_pin = r 2 s.wait_pin
  ; wait_pol = r 1 s.wait_pol
  ; trig_id = r 2 s.trig_id
  ; sync_wait = r 1 s.sync_wait
  ; sync_pin = r 2 s.sync_pin
  ; last_pin = r 1 s.last_pin
  ; halted = reg (Pe_util.spec_clear_to (Reg_spec.clock spec) (Reg_spec.clear spec) vdd) ~enable:vdd s.halted
  ; fault = r 1 s.fault
  ; tmo = r 1 s.tmo
  ; ts_cap = r 16 s.ts_cap
  ; cutthru = r 1 s.cutthru
  }

let npc_of i s dec rf wd es act =
  let delay_n = Pe_lane_comb.delay_value (select i.Pe_lane_intf.I.instr 10 0) rf.Pe_regfile.O.xreg rf.yreg in
  let wait_now = Pe_lane_comb.wait_hit_imm i.instr i.pin_in s.Pe_lane_impl.pin_prev in
  let fifo_ready =
    s.cutthru
    |: (bit i.instr 10 &: ~:(i.tx_empty))
    |: (~:(bit i.instr 10) &: ~:(i.rx_full))
  in
  let jmp_take =
    Pe_lane_comb.jmp_take dec.Pe_decode.O.f_rrr rf.acc (Pe_util.pin4 i.pin_in s.jmp_pin) s.tmo
      i.tx_empty
  in
  let wait_hit =
    Pe_lane_comb.wait_hit_st s.wait_mode s.wait_pin s.wait_pol i.pin_in s.pin_prev
  in
  let npc_st =
    Pe_lane_npc.npc_stall s.state s.pc s.delay_cnt wait_hit wd.Pe_watchdog.O.expired s.fifo_pull
      i.tx_empty i.rx_full i.trig_in s.trig_id s.sync_wait es.Pe_edge_sync.O.any_edge
  in
  let npc_ex =
    Pe_lane_npc.npc_exec s.pc i.instr dec.opcode dec.illegal delay_n wait_now fifo_ready
      ((dec.opcode ==:. Pe_isa.op_trig) &: bit i.instr 10)
      ((dec.opcode ==:. Pe_isa.op_sync) &: (dec.f_rrr ==:. Pe_isa.sync_edge))
      jmp_take (select i.instr 7 0) (rf.rdata <>:. 1) (select i.instr 7 0)
  in
  Pe_lane_npc.npc_value act s.state s.pc npc_st npc_ex

let wb_of i s dec rf alu crc es act =
  let status =
    Pe_lane_comb.status_byte s.Pe_lane_impl.fault s.last_pin i.Pe_lane_intf.I.rx_full i.rx_empty
      i.tx_full i.tx_empty s.tmo rf.Pe_regfile.O.acc
  in
  let fifo = Pe_lane_comb.fifo_stat i.rx_level i.tx_level in
  let pin_sel = Pe_util.pin4 i.pin_in dec.Pe_decode.O.f_pin in
  let delay_bad =
    (dec.opcode ==:. Pe_isa.op_delay) &: Pe_lane_comb.delay_illegal i.instr
  in
  let exec_wb =
    Pe_lane_wb.wb_exec_ts dec.opcode dec.f_rrr dec.f_sss dec.f_bit rf.osr rf.isr pin_sel
      rf.rdata rf.rdata2 alu.Pe_alu.O.result i.instr i.tx_empty i.tx_rdata crc.Pe_crc.O.crc_out
      es.Pe_edge_sync.O.nrzi_bit (es.stuff_drop @: es.stuff_err) (es.man_viol @: es.man_bit)
      es.maj_bit status s.ts_cap fifo
  in
  Pe_lane_wb.wb_value act s.state s.fifo_pull i.tx_empty i.tx_rdata dec.illegal delay_bad
    dec.opcode exec_wb

