(* pe_core host, FIFO, trigger, CRC config, and lane wiring. *)

open Hardcaml
open Signal

let finish scope (i : _ Pe_core_intf.I.t) rst run_en fetch_valid cycle_cnt npc0 npc1
    imem_we imem_addr imem_wdata imem hb =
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
  let tx_in = Array.init 2 (fun _ -> wire 1, wire 8) in
  let rx_out = Array.init 2 (fun _ -> wire 1) in
  let fifo push din pop =
    Pe_fifo.create scope { Pe_fifo.I.clk = i.clk; rst_n = rst; push; pop; din }
  in
  let tx_fifo n pop = fifo (fst tx_in.(n)) (snd tx_in.(n)) pop in
  let tx0 = tx_fifo 0 tx0_pop in
  let tx1 = tx_fifo 1 tx1_pop in
  let rx0 = fifo rx0_push rx0_wdata rx_out.(0) in
  let rx1 = fifo rx1_push rx1_wdata rx_out.(1) in
  let feed, bufs =
    Pe_core_bufs.create scope i.clk rst hb ~tx_push ~tx_lane ~tx_data ~rx_pop ~rx_lane
      ~tx:[| tx0; tx1 |] ~rx:[| rx0; rx1 |]
  in
  for n = 0 to 1 do
    fst tx_in.(n) <== feed.push.(n);
    snd tx_in.(n) <== feed.din.(n);
    rx_out.(n) <== feed.pop.(n)
  done;
  Pe_core_run.finish scope i rst run_en fetch_valid cycle_cnt npc0 npc1 imem_we
    imem_addr imem_wdata imem tx_push tx_lane tx_data rx_pop rx_lane tx0 tx1 rx0 rx1
    tx0_pop tx1_pop rx0_push rx1_push rx0_wdata rx1_wdata bufs
