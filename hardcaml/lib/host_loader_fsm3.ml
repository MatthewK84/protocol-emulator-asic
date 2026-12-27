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
  let cfg_lane, cfg_idx, cfg_data = Host_loader_hold.cfg spec cfg b1 b2 byte_in in
  let tx_lane, tx_data = Host_loader_hold.tx spec tx_ok b1 byte_in in
  let crc_lane, crc_field, crc_word =
    Host_loader_hold.crc spec crc b1 b2 b3 b4 b5 byte_in
  in
  let edge_lane, edge_cfg = Host_loader_hold.edge spec edge b1 byte_in in
  { Host_loader_intf.O.miso
  ; ready = Host_loader_hold.ready i.clk i.rst_n
  ; imem_we
  ; imem_addr
  ; imem_wdata
  ; cfg_we = r1 cfg
  ; cfg_lane
  ; cfg_idx
  ; cfg_data
  ; tx_push = r1 tx_ok
  ; tx_lane
  ; tx_data
  ; rx_pop = r1 (rx &: ~:(mux2 (bit byte_in 0) i.rx_empty1 i.rx_empty0))
  ; rx_lane = Host_loader_hold.rx_lane spec rx byte_in
  ; start_pulse = r1 start
  ; halt_pulse = r1 halt
  ; eng_rst_pulse = r1 (fire &: (byte_idx ==:. 0) &: (byte_in ==:. Pe_host.h_eng_rst))
  ; lane_mask = Host_loader_hold.mask spec (start |: halt) byte_in
  ; crc_we = r1 crc
  ; crc_lane
  ; crc_field
  ; crc_word
  ; edge_we = r1 edge
  ; edge_lane
  ; edge_cfg
  ; sticky_fault = sticky
  }
