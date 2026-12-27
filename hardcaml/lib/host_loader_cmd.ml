(* Host command decode for payload bytes. *)

open Hardcaml
open Signal

let legal cmd =
  (cmd ==:. Pe_host.h_nop)
  |: (cmd ==:. Pe_host.h_id)
  |: (cmd ==:. Pe_host.h_wr_imem)
  |: (cmd ==:. Pe_host.h_rd_imem)
  |: (cmd ==:. Pe_host.h_wr_cfg)
  |: (cmd ==:. Pe_host.h_rd_stat)
  |: (cmd ==:. Pe_host.h_tx_push)
  |: (cmd ==:. Pe_host.h_rx_pop)
  |: (cmd ==:. Pe_host.h_start)
  |: (cmd ==:. Pe_host.h_halt)
  |: (cmd ==:. Pe_host.h_eng_rst)
  |: (cmd ==:. Pe_host.h_rd_ts)
  |: (cmd ==:. Pe_host.h_wr_crc)
  |: (cmd ==:. Pe_host.h_wr_edge)
  |: (cmd ==:. Pe_host.h_rd_fault)
  |: (cmd ==:. Pe_host.h_tx_burst)
  |: (cmd ==:. Pe_host.h_rx_burst)
  |: (cmd ==:. Pe_host.h_buf_cfg)
  |: (cmd ==:. Pe_host.h_rd_level)
  |: (cmd ==:. Pe_host.h_wr_imem_lane)
  |: (cmd ==:. Pe_host.h_rd_imem_lane)

let resp0 cmd status fault =
  mux2 (cmd ==:. Pe_host.h_id) (Pe_util.u 0xD2 8)
    (mux2 (cmd ==:. Pe_host.h_rd_stat) status
       (mux2 (cmd ==:. Pe_host.h_rd_fault) fault (zero 8)))

let lane_ok b = select b 7 1 ==:. 0

let cfg_ok b1 b2 = lane_ok b1 &: (select b2 7 3 ==:. 0)

let crc_ok b1 b2 = lane_ok b1 &: (select b2 7 2 ==:. 0)
