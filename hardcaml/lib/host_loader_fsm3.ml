(* Host loader registered one-cycle side-effect pulses matching src/host_loader.v. *)

open Hardcaml
open Signal

let outputs i spec byte_stb byte_in byte_idx cmd b1 b2 b3 b4 b5 sticky imem_we imem_addr
    imem_wdata _resp miso =
  let fire = byte_stb &: ~:(i.Host_loader_intf.I.cs_n) in
  let idx n = fire &: (byte_idx ==:. n) in
  let start = idx 1 &: (cmd ==:. Pe_host.h_start) in
  let halt = idx 1 &: (cmd ==:. Pe_host.h_halt) in
  let cfg = idx 3 &: (cmd ==:. Pe_host.h_wr_cfg) &: Host_loader_cmd.cfg_ok b1 b2 in
  let tx_ok =
    idx 2 &: (cmd ==:. Pe_host.h_tx_push) &: Host_loader_cmd.lane_ok b1
    &: ~:(mux2 (bit b1 0) i.tx_full1 i.tx_full0)
  in
  let rx = idx 1 &: (cmd ==:. Pe_host.h_rx_pop) &: Host_loader_cmd.lane_ok byte_in in
  let crc = idx 6 &: (cmd ==:. Pe_host.h_wr_crc) &: Host_loader_cmd.crc_ok b1 b2 in
  let edge = idx 2 &: (cmd ==:. Pe_host.h_wr_edge) &: Host_loader_cmd.lane_ok b1 in
  let r1 s = reg spec ~enable:vdd s in
  { Host_loader_intf.O.miso
  ; ready = vdd
  ; imem_we
  ; imem_addr
  ; imem_wdata
  ; cfg_we = r1 cfg
  ; cfg_lane = bit b1 0
  ; cfg_idx = select b2 2 0
  ; cfg_data = b3
  ; tx_push = r1 tx_ok
  ; tx_lane = bit b1 0
  ; tx_data = b2
  ; rx_pop = r1 (rx &: ~:(mux2 (bit byte_in 0) i.rx_empty1 i.rx_empty0))
  ; rx_lane = bit byte_in 0
  ; start_pulse = r1 start
  ; halt_pulse = r1 halt
  ; eng_rst_pulse = r1 (fire &: (byte_idx ==:. 0) &: (byte_in ==:. Pe_host.h_eng_rst))
  ; lane_mask = select b1 1 0
  ; crc_we = r1 crc
  ; crc_lane = bit b1 0
  ; crc_field = select b2 1 0
  ; crc_word = b3 @: b4 @: b5 @: byte_in
  ; edge_we = r1 edge
  ; edge_lane = bit b1 0
  ; edge_cfg = b2
  ; sticky_fault = sticky
  }
