(* pe_core finish: host, memories, lanes, pin mux. *)

open Hardcaml
open Signal

let finish scope (i : _ Pe_core_intf.I.t) rst spec run_en fetch_valid cycle_cnt =
  ignore spec;
  let npc0 = wire 8 in
  let npc1 = wire 8 in
  let imem_we = wire 2 in
  let hb = Pe_core_bufs.host_wires () in
  let imem_addr = wire 8 in
  let imem_wdata = wire 16 in
  let imem =
    Pe_imem.create scope
      { Pe_imem.I.clk = i.clk
      ; rst_n = rst
      ; host_sel = ~:run_en
      ; we = imem_we
      ; rsel_h = hb.imem_rsel
      ; waddr = imem_addr
      ; wdata = imem_wdata
      ; raddr0 = npc0
      ; raddr1 = npc1
      ; raddr_h = imem_addr
      }
  in
  Pe_core_wires.finish scope i rst run_en fetch_valid cycle_cnt npc0 npc1 imem_we
    imem_addr imem_wdata imem hb
