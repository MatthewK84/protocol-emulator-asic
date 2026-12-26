(* Instantiate both lanes, trigger bus, latency monitor, and host loader. *)

open Hardcaml
open Signal

let crc_lane clk rst we field word =
  let spec = Pe_util.spec clk rst in
  let spec_poly = Pe_util.spec_clear_to clk (~:rst) (Pe_util.u 0x8005 32) in
  let spec_init = Pe_util.spec_clear_to clk (~:rst) (Pe_util.u 0xFFFF 32) in
  let spec_w = Pe_util.spec_clear_to clk (~:rst) (Pe_util.u 16 6) in
  let poly = reg_fb spec_poly ~width:32 ~f:(fun p -> mux2 (we &: (field ==:. 0)) word p) in
  let init = reg_fb spec_init ~width:32 ~f:(fun p -> mux2 (we &: (field ==:. 1)) word p) in
  let xorv = reg_fb spec ~width:32 ~f:(fun p -> mux2 (we &: (field ==:. 2)) word p) in
  let width = reg_fb spec_w ~width:6 ~f:(fun p -> mux2 (we &: (field ==:. 3)) (select word 5 0) p) in
  let refin = reg_fb spec ~width:1 ~f:(fun p -> mux2 (we &: (field ==:. 3)) (bit word 6) p) in
  let refout = reg_fb spec ~width:1 ~f:(fun p -> mux2 (we &: (field ==:. 3)) (bit word 7) p) in
  (poly, init, xorv, width, refin, refout)

let lane scope clk rst run start halt eng instr pin tx rx trig cyc crc edge cfg_we cfg_idx
    cfg_data reset_pc =
  Pe_lane.create ~reset_pc scope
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
    ; crc_poly = (let a, _, _, _, _, _ = crc in a)
    ; crc_init = (let _, b, _, _, _, _ = crc in b)
    ; crc_xor = (let _, _, c, _, _, _ = crc in c)
    ; crc_width = (let _, _, _, d, _, _ = crc in d)
    ; crc_refin = (let _, _, _, _, e, _ = crc in e)
    ; crc_refout = (let _, _, _, _, _, f = crc in f)
    ; edge_cfg = edge
    ; cfg_we
    ; cfg_idx
    ; cfg_data
    }
