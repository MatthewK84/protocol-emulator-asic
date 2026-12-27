(* Full pe_core datapath after FIFO instantiation. *)

open Hardcaml
open Signal

let finish scope (i : _ Pe_core_intf.I.t) rst run_en fetch_valid cycle_cnt npc0 npc1
    imem_we imem_addr imem_wdata imem tx_push tx_lane tx_data rx_pop rx_lane tx0 tx1 rx0
    rx1 tx0_pop tx1_pop rx0_push rx1_push rx0_wdata rx1_wdata bufs =
  let spec = Pe_util.spec i.clk rst in
  let crc_we = wire 1 in
  let crc_lane_s = wire 1 in
  let crc_field = wire 2 in
  let crc_word = wire 32 in
  let edge_we, edge_lane = wire 1, wire 1 in
  let edge_cfg_w = wire 8 in
  let c0 = Pe_core_lanes.crc_lane i.clk rst (crc_we &: ~:crc_lane_s) crc_field crc_word in
  let c1 = Pe_core_lanes.crc_lane i.clk rst (crc_we &: crc_lane_s) crc_field crc_word in
  let edge0 = reg_fb spec ~width:8 ~f:(fun e -> mux2 (edge_we &: ~:edge_lane) edge_cfg_w e) -- "edge0" in
  let edge1 = reg_fb spec ~width:8 ~f:(fun e -> mux2 (edge_we &: edge_lane) edge_cfg_w e) -- "edge1" in
  let tset0 = wire 4 in
  let tclr0 = wire 4 in
  let tset1 = wire 4 in
  let tclr1 = wire 4 in
  let trig =
    Pe_trig.create scope
      { Pe_trig.I.clk = i.clk; rst_n = rst; set0 = tset0; clr0 = tclr0; set1 = tset1
      ; clr1 = tclr1; ext_trig = bit i.ui_sync 5 }
  in
  let start = wire 1 in
  let halt = wire 1 in
  let eng = wire 1 in
  let mask = wire 2 in
  let cfg_we = wire 1 in
  let cfg_lane = wire 1 in
  let cfg_idx = wire 3 in
  let cfg_data = wire 8 in
  let run = run_en &: fetch_valid in
  let l0 =
    Pe_core_lanes.lane scope i.clk rst run (start &: bit mask 0) (halt &: bit mask 0) eng
      imem.Pe_imem.O.rdata0 (select i.uio_sync 3 0) tx0 rx0 trig.Pe_trig.O.trig cycle_cnt
      c0
      edge0 (cfg_we &: ~:cfg_lane) cfg_idx cfg_data 0
  in
  let l1 =
    Pe_core_lanes.lane scope i.clk rst run (start &: bit mask 1) (halt &: bit mask 1) eng
      imem.Pe_imem.O.rdata1 (select i.uio_sync 7 4) tx1 rx1 trig.Pe_trig.O.trig cycle_cnt
      c1
      edge1 (cfg_we &: cfg_lane) cfg_idx cfg_data 128
  in
  npc0 <== l0.Pe_lane_intf.O.npc;
  npc1 <== l1.Pe_lane_intf.O.npc;
  tx0_pop <== l0.Pe_lane_intf.O.tx_pop;
  tx1_pop <== l1.Pe_lane_intf.O.tx_pop;
  rx0_push <== l0.Pe_lane_intf.O.rx_push;
  rx1_push <== l1.Pe_lane_intf.O.rx_push;
  rx0_wdata <== l0.Pe_lane_intf.O.rx_wdata;
  rx1_wdata <== l1.Pe_lane_intf.O.rx_wdata;
  tset0 <== l0.Pe_lane_intf.O.trig_set;
  tclr0 <== l0.Pe_lane_intf.O.trig_clr;
  tset1 <== l1.Pe_lane_intf.O.trig_set;
  tclr1 <== l1.Pe_lane_intf.O.trig_clr;
  Pe_core_host2.finish scope i rst cycle_cnt imem l0 l1 tx0 tx1 rx0 rx1 trig imem_we imem_addr
    imem_wdata tx_push tx_lane tx_data rx_pop rx_lane start halt eng mask cfg_we cfg_lane
    cfg_idx cfg_data crc_we crc_lane_s crc_field crc_word edge_we edge_lane
    edge_cfg_w bufs
