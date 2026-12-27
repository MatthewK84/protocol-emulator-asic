(* pe_core elaboration: IMEM, FIFOs, triggers, lanes, host, latency monitor. *)

open Hardcaml
open Signal

let fifo scope clk rst push pop din =
  Pe_fifo.hierarchical scope { Pe_fifo.I.clk; rst_n = rst; push; pop; din }

let lane scope clk rst run start halt eng instr pin tx rx trig cyc crc edge cfg reset_pc
    cfg_we =
  Pe_lane.hierarchical ~reset_pc scope
    { Pe_lane.I.clk
    ; rst_n = rst
    ; run_en = run
    ; start
    ; halt_req = halt
    ; eng_reset = eng
    ; instr
    ; pin_in = pin
    ; tx_empty = tx.Pe_fifo.O.empty
    ; tx_full = tx.full
    ; tx_rdata = tx.dout
    ; rx_empty = rx.Pe_fifo.O.empty
    ; rx_full = rx.full
    ; tx_level = tx.level
    ; rx_level = rx.level
    ; trig_in = trig
    ; cycle_cnt = cyc
    ; crc_poly = crc.(0)
    ; crc_init = crc.(1)
    ; crc_xor = crc.(2)
    ; crc_width = crc.(3)
    ; crc_refin = crc.(4)
    ; crc_refout = crc.(5)
    ; edge_cfg = edge
    ; cfg_we
    ; cfg_idx = cfg.(0)
    ; cfg_data = cfg.(1)
    }

let create scope (i : _ Pe_core_intf.I.t) : _ Pe_core_intf.Dbg.t =
  let rst = i.rst_n &: i.ena in
  let spec = Pe_util.spec i.clk rst in
  let step_d = reg spec ~enable:vdd (bit i.ui_sync 4) -- "step_d" in
  let step_d2 = reg spec ~enable:vdd step_d -- "step_d2" in
  (* HOST_STEP window: one cycle to fetch, one to execute. *)
  let step_win = (bit i.ui_sync 4 &: ~:step_d) |: (step_d &: ~:step_d2) in
  let run_en = bit i.ui_sync 3 |: step_win in
  let fetch_valid = reg spec ~enable:vdd run_en -- "fetch_valid" in
  let cycle_cnt = reg_fb spec ~width:16 ~f:(fun c -> c +:. 1) -- "cycle_cnt" in
  Pe_core_body2.finish scope i rst spec run_en fetch_valid cycle_cnt
