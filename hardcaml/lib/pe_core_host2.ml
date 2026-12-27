(* Host loader with live FIFO/IMEM/status, plus output packing. *)

open Hardcaml
open Signal

let finish scope (i : _ Pe_core_intf.I.t) rst cycle_cnt imem l0 l1 tx0 tx1 rx0 rx1 trig imem_we
    imem_addr imem_wdata tx_push tx_lane tx_data rx_pop rx_lane start halt eng mask cfg_we
    cfg_lane cfg_idx cfg_data crc_we crc_lane crc_field crc_word edge_we edge_lane
    edge_cfg (bufs : Pe_core_bufs.view) =
  let host_fault, host_ready = wire 1, wire 1 in
  let status =
    Pe_core_out.status l1.Pe_lane_intf.O.tmo_flag l0.Pe_lane_intf.O.tmo_flag host_fault
      l0.Pe_lane_intf.O.fault l1.Pe_lane_intf.O.fault bufs.rx_empty.(1)
      bufs.rx_empty.(0) l1.Pe_lane_intf.O.halted l0.Pe_lane_intf.O.halted host_ready
  in
  let faultb = Pe_core_out.fault_byte l1.fault l0.fault host_fault in
  let h =
    Host_loader.create scope
      { Host_loader.I.clk = i.clk
      ; rst_n = rst
      ; sck = bit i.ui_sync 0
      ; cs_n = bit i.ui_sync 1
      ; mosi = bit i.ui_sync 2
      ; imem_rdata = imem.Pe_imem.O.rdata_h
      ; tx_full0 = bufs.tx_full.(0)
      ; tx_full1 = bufs.tx_full.(1)
      ; rx_data0 = bufs.rx_data.(0)
      ; rx_data1 = bufs.rx_data.(1)
      ; rx_empty0 = bufs.rx_empty.(0)
      ; rx_empty1 = bufs.rx_empty.(1)
      ; status_byte = status
      ; fault_byte = faultb
      ; ts0 = l0.Pe_lane_intf.O.ts_cap
      ; ts1 = l1.Pe_lane_intf.O.ts_cap
      ; tx_level = bufs.tx_level
      ; rx_level = bufs.rx_level
      }
  in
  imem_we <== h.Host_loader_intf.O.imem_we;
  Pe_core_bufs.connect bufs.host h;
  imem_addr <== h.imem_addr;
  imem_wdata <== h.imem_wdata;
  tx_push <== h.tx_push;
  tx_lane <== h.tx_lane;
  tx_data <== h.tx_data;
  rx_pop <== h.rx_pop;
  rx_lane <== h.rx_lane;
  start <== h.start_pulse;
  halt <== h.halt_pulse;
  eng <== h.eng_rst_pulse;
  mask <== h.lane_mask;
  cfg_we <== h.cfg_we;
  cfg_lane <== h.cfg_lane;
  cfg_idx <== h.cfg_idx;
  cfg_data <== h.cfg_data;
  crc_we <== h.crc_we;
  crc_lane <== h.crc_lane;
  crc_field <== h.crc_field;
  crc_word <== h.crc_word;
  edge_we <== h.edge_we;
  edge_lane <== h.edge_lane;
  edge_cfg <== h.edge_cfg;
  host_fault <== h.sticky_fault;
  host_ready <== h.ready;
  Pe_core_pack.pack_dbg i imem l0 l1 tx0 tx1 rx0 rx1 trig cycle_cnt h bufs
