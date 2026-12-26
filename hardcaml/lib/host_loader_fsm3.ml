(* Host loader registered side-effect outputs. *)

open Hardcaml
open Signal

let fire_at active byte_stb byte_idx n cmd c =
  active &: byte_stb &: (byte_idx ==:. n) &: (cmd ==:. c)

let outputs i spec byte_idx cmd b1 b2 b3 b4 b5 sticky imem_we imem_addr imem_wdata
    _resp miso =
  let active = ~:(i.Host_loader_intf.I.cs_n) in
  (* Side effects are derived from the registered command state after a byte. *)
  ignore b5;
  let eng_rst_pulse = cmd ==:. Pe_host.h_eng_rst &: (byte_idx ==:. 1) in
  ignore spec;
  ignore active;
  ignore fire_at;
  { Host_loader_intf.O.miso
  ; ready = vdd
  ; imem_we
  ; imem_addr
  ; imem_wdata
  ; cfg_we =
      (cmd ==:. Pe_host.h_wr_cfg) &: (byte_idx ==:. 4) &: Host_loader_cmd.cfg_ok b1 b2
  ; cfg_lane = bit b1 0
  ; cfg_idx = select b2 2 0
  ; cfg_data = b3
  ; tx_push =
      (cmd ==:. Pe_host.h_tx_push) &: (byte_idx ==:. 3) &: Host_loader_cmd.lane_ok b1
      &: ~:(mux2 (bit b1 0) i.tx_full1 i.tx_full0)
  ; tx_lane = bit b1 0
  ; tx_data = b2
  ; rx_pop =
      (cmd ==:. Pe_host.h_rx_pop) &: (byte_idx ==:. 2) &: Host_loader_cmd.lane_ok b1
      &: ~:(mux2 (bit b1 0) i.rx_empty1 i.rx_empty0)
  ; rx_lane = bit b1 0
  ; start_pulse = (cmd ==:. Pe_host.h_start) &: (byte_idx ==:. 2)
  ; halt_pulse = (cmd ==:. Pe_host.h_halt) &: (byte_idx ==:. 2)
  ; eng_rst_pulse
  ; lane_mask = select b1 1 0
  ; crc_we =
      (cmd ==:. Pe_host.h_wr_crc) &: (byte_idx ==:. 7) &: Host_loader_cmd.crc_ok b1 b2
  ; crc_lane = bit b1 0
  ; crc_field = select b2 1 0
  ; crc_word = b3 @: b4 @: b5 @: b2
  ; edge_we =
      (cmd ==:. Pe_host.h_wr_edge) &: (byte_idx ==:. 3) &: Host_loader_cmd.lane_ok b1
  ; edge_lane = bit b1 0
  ; edge_cfg = b2
  ; sticky_fault = sticky
  }
