(* pe_lane finish: next-state, writeback, pulses, outputs. *)

open Hardcaml
open Signal

let finish ~reset_pc i spec s_w dec rf alu wd crc es crc_init_p crc_step_p crc_step_b
    edge_clear wd_load wd_tick wb_we wb_addr wb_data =
  let lrst = Pe_lane_intf.local_rst_n i.Pe_lane_intf.I.rst_n i.eng_reset in
  let act = Pe_lane_intf.active lrst s_w.Pe_lane_impl.halted i.run_en i.halt_req i.start in
  let nrun = Pe_lane_create.next_run i s_w dec rf wd es in
  let nxt = Pe_lane_create.next_ctrl i s_w nrun in
  let s_r = Pe_lane_create.reg_st spec ~reset_pc:(Pe_util.u reset_pc 8) nxt in
  Pe_lane_impl.assign_st s_w s_r;
  let wb = Pe_lane_create.wb_of i s_w dec rf alu crc es act in
  wb_we <== wb.we;
  wb_addr <== wb.waddr;
  wb_data <== wb.wdata;
  let p = Pe_lane_create.pulses i s_w dec rf act in
  crc_init_p <== reg spec ~enable:vdd p.crc_init;
  crc_step_p <== reg spec ~enable:vdd p.crc_step;
  crc_step_b <== reg spec ~enable:vdd (mux2 p.crc_step p.crc_bit crc_step_b);
  edge_clear <== reg (Pe_util.spec_clear_to i.clk (~:lrst) vdd) ~enable:vdd p.edge_clear;
  wd_load <== reg spec ~enable:vdd p.wd_load;
  wd_tick <== reg spec ~enable:vdd p.wd_tick;
  (* src/pe_lane.v holds rx_wdata unless a push writes ISR. *)
  let rx_wdata_q = wire 8 -- "rx_wdata" in
  rx_wdata_q <== reg spec ~enable:vdd (mux2 p.rx_push p.rx_wdata rx_wdata_q);
  { Pe_lane_intf.O.pc = s_w.pc
  ; npc = Pe_lane_create.npc_of i s_w dec rf wd es act
  ; pin_out = s_w.pin_out
  ; pin_oe = s_w.pin_oe
  ; tx_pop = reg spec ~enable:vdd p.tx_pop
  ; rx_push = reg spec ~enable:vdd p.rx_push
  ; rx_wdata = rx_wdata_q
  ; trig_set = reg spec ~enable:vdd p.trig_set
  ; trig_clr = reg spec ~enable:vdd p.trig_clr
  ; halted = s_w.halted
  ; fault = s_w.fault
  ; tmo_flag = s_w.tmo
  ; ts_cap = s_w.ts_cap
  ; cutthru = s_w.cutthru
  ; fifo_stall = s_w.state ==:. Pe_isa.st_fifo
  ; dbg_regs =
      rf.Pe_regfile.O.wdh @: rf.wdl @: rf.cnt @: rf.isr @: rf.osr @: rf.yreg @: rf.xreg
      @: rf.acc
  ; dbg_crc = crc.Pe_crc.O.crc_raw
  ; dbg_wd = wd.Pe_watchdog.O.count
  }
