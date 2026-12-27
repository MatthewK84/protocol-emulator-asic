(* pe_lane register body. Split from pe_lane.ml to keep each let short. *)

open Hardcaml
open Signal

let create ~reset_pc scope (i : _ Pe_lane_intf.I.t) : _ Pe_lane_intf.O.t =
  let lrst = Pe_lane_intf.local_rst_n i.rst_n i.eng_reset in
  let spec = Pe_util.spec i.clk lrst in
  let s_w = Pe_lane_impl.wire_st () in
  let dec = Pe_decode.create scope { Pe_decode.I.instr = i.instr } in
  let crc_init_p = wire 1 -- "crc_init_p" in
  let crc_step_p = wire 1 -- "crc_step_p" in
  let crc_step_b = wire 1 -- "crc_step_b" in
  let edge_clear = wire 1 -- "edge_clear" in
  let wd_load = wire 1 -- "wd_load" in
  let wd_tick = wire 1 -- "wd_tick" in
  let wb_we = wire 1 in
  let wb_addr = wire 3 in
  let wb_data = wire 8 in
  let rf =
    Pe_regfile.create scope
      { Pe_regfile.I.clk = i.clk; rst_n = lrst; we = wb_we; waddr = wb_addr
      ; wdata = wb_data; raddr = dec.f_rrr; raddr2 = dec.f_sss }
  in
  let alu =
    Pe_alu.create scope
      { Pe_alu.I.op = dec.f_rrr; a = rf.rdata2; y = rf.yreg; imm5 = dec.f_imm5 }
  in
  let wd =
    Pe_watchdog.create scope
      { Pe_watchdog.I.clk = i.clk; rst_n = lrst; load = wd_load; tick = wd_tick
      ; load_val = rf.wdh @: rf.wdl }
  in
  let crc =
    Pe_crc.create scope
      { Pe_crc.I.clk = i.clk; rst_n = lrst; init_pulse = crc_init_p
      ; step_pulse = crc_step_p; step_bit = crc_step_b; poly = i.crc_poly
      ; init_val = i.crc_init; xorout = i.crc_xor; width = i.crc_width
      ; refin = i.crc_refin; refout = i.crc_refout }
  in
  let act = Pe_lane_intf.active lrst s_w.halted i.run_en i.halt_req i.start in
  let ex_sync =
    act &: (s_w.state ==:. Pe_isa.st_exec) &: (dec.opcode ==:. Pe_isa.op_sync)
  in
  let is_man = dec.f_rrr ==:. Pe_isa.sync_man in
  let es =
    Pe_edge_sync.create scope
      { Pe_edge_sync.I.clk = i.clk; rst_n = lrst
      ; sample_en = i.run_en &: ~:(s_w.halted)
      ; pin_sample = Pe_util.pin4 i.pin_in s_w.sync_pin
      ; clear = edge_clear; osr_cfg = select i.edge_cfg 2 0
      ; bit_strobe = ex_sync &: (is_man |: (dec.f_rrr ==:. Pe_isa.sync_nrzi))
      ; bit_man = is_man
      ; bit_pin = Pe_util.pin4 i.pin_in (select i.instr 1 0)
      ; bit_clear = ex_sync &: (dec.f_rrr ==:. Pe_isa.sync_rst) }
  in
  Pe_lane_body2.finish ~reset_pc i spec s_w dec rf alu wd crc es crc_init_p crc_step_p
    crc_step_b edge_clear wd_load wd_tick wb_we wb_addr wb_data
