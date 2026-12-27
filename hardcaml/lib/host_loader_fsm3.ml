(* Host loader registered one-cycle side-effect pulses matching src/host_loader.v. *)

open Hardcaml
open Signal

let outputs (i : _ Host_loader_intf.I.t) spec fire byte_in byte_idx cmd b1 b2 b3 b4 b5
    sticky (imem : Host_loader_imem.t) take flush miso =
  let idx n = fire &: (byte_idx ==:. n) in
  let start = idx 1 &: (cmd ==:. Pe_host.h_start) in
  let halt = idx 1 &: (cmd ==:. Pe_host.h_halt) in
  let cfg = idx 3 &: (cmd ==:. Pe_host.h_wr_cfg) &: Host_loader_cmd.cfg_ok b1 b2 in
  let tx_ok =
    idx 2 &: Host_loader_burst.push_cmd cmd &: Host_loader_cmd.lane_ok b1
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
  let buf = idx 2 &: (cmd ==:. Pe_host.h_buf_cfg) &: Host_loader_burst.buf_ok b1 in
  let buf_ctrl, buf_start = Host_loader_hold.buf spec buf b1 byte_in in
  let edge_lane, edge_cfg = Host_loader_hold.edge spec edge b1 byte_in in
  { Host_loader_intf.O.miso
  ; ready = Host_loader_hold.ready i.clk i.rst_n
  ; imem_we = imem.we
  ; imem_rsel = imem.rsel
  ; imem_addr = imem.addr
  ; imem_wdata = imem.wdata
  ; cfg_we = r1 cfg
  ; cfg_lane
  ; cfg_idx
  ; cfg_data
  ; tx_push = r1 tx_ok
  ; tx_lane
  ; tx_data
  ; tx_flush = r1 flush
  ; buf_cfg_we = r1 buf
  ; buf_ctrl
  ; buf_start
  ; rx_pop = r1 (take |: (rx &: ~:(mux2 (bit byte_in 0) i.rx_empty1 i.rx_empty0)))
  ; rx_lane = Host_loader_hold.rx_lane spec rx take b1 byte_in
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
