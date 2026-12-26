(* pe_core host, FIFO, trigger, CRC config, and lane wiring. *)

open Hardcaml
open Signal

let finish scope (i : _ Pe_core_intf.I.t) rst run_en fetch_valid cycle_cnt npc0 npc1
    imem_we imem_addr imem_wdata imem =
  let tx_push = wire 1 in
  let tx_lane = wire 1 in
  let tx_data = wire 8 in
  let rx_pop = wire 1 in
  let rx_lane = wire 1 in
  let tx0_pop = wire 1 in
  let tx1_pop = wire 1 in
  let rx0_push = wire 1 in
  let rx1_push = wire 1 in
  let rx0_wdata = wire 8 in
  let rx1_wdata = wire 8 in
  let tx0 =
    Pe_fifo.create scope
      { Pe_fifo.I.clk = i.clk; rst_n = rst; push = tx_push &: ~:tx_lane; pop = tx0_pop
      ; din = tx_data }
  in
  let tx1 =
    Pe_fifo.create scope
      { Pe_fifo.I.clk = i.clk; rst_n = rst; push = tx_push &: tx_lane; pop = tx1_pop
      ; din = tx_data }
  in
  let rx0 =
    Pe_fifo.create scope
      { Pe_fifo.I.clk = i.clk; rst_n = rst; push = rx0_push; pop = rx_pop &: ~:rx_lane
      ; din = rx0_wdata }
  in
  let rx1 =
    Pe_fifo.create scope
      { Pe_fifo.I.clk = i.clk; rst_n = rst; push = rx1_push; pop = rx_pop &: rx_lane
      ; din = rx1_wdata }
  in
  Pe_core_run.finish scope i rst run_en fetch_valid cycle_cnt npc0 npc1 imem_we
    imem_addr imem_wdata imem tx_push tx_lane tx_data rx_pop rx_lane tx0 tx1 rx0 rx1
    tx0_pop tx1_pop rx0_push rx1_push rx0_wdata rx1_wdata
