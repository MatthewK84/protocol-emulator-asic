(* Burst, buffer, and per-lane program commands of the host loader. *)

open Hardcaml
open Signal

let is cmd op = cmd ==:. op
let push_cmd cmd = is cmd Pe_host.h_tx_push |: is cmd Pe_host.h_tx_burst
let burst_cmd cmd = is cmd Pe_host.h_tx_burst |: is cmd Pe_host.h_rx_burst

(* A burst stays at byte 2 for as long as the host keeps clocking. *)
let hold_index cmd byte_idx = burst_cmd cmd &: (byte_idx ==:. 2)

(* The byte that answers a pop. A burst keeps its lane in b1. *)
let pop_byte (i : _ Host_loader_intf.I.t) byte_idx byte_in b1 =
  let lane = mux2 (byte_idx ==:. 1) (bit byte_in 0) (bit b1 0) in
  let empty = mux2 lane i.rx_empty1 i.rx_empty0 in
  empty, mux2 empty (zero 8) (mux2 lane i.rx_data1 i.rx_data0)

let rx_load fire byte_idx byte_in cmd b1 =
  let ok =
    mux2 (byte_idx ==:. 1) (Host_loader_cmd.lane_ok byte_in)
      ((byte_idx <>:. 0) &: Host_loader_cmd.lane_ok b1)
  in
  fire &: is cmd Pe_host.h_rx_burst &: ok

(* A burst byte leaves its queue once the host starts to clock it out. *)
let live_and_take i spec cs_fall fire first_edge byte_idx byte_in cmd b1 =
  let live = wire 1 -- "burst_live" in
  let take = live &: first_edge in
  let load = rx_load fire byte_idx byte_in cmd b1 in
  let empty, _ = pop_byte i byte_idx byte_in b1 in
  live <== reg spec ~enable:vdd (mux2 load ~:empty (live &: ~:(cs_fall |: take)));
  take

let level (i : _ Host_loader_intf.I.t) spec at_level byte_in =
  let sel = mux2 (bit byte_in 0) i.rx_level (gnd @: i.tx_level) in
  let ok = at_level &: Host_loader_cmd.lane_ok byte_in in
  let low = reg_fb spec ~width:8 ~f:(fun old -> mux2 ok (select sel 7 0) old) in
  let high = mux2 ok (concat_msb [ bit sel 11; zero 4; select sel 10 8 ]) (zero 8) in
  high, low

let buf_ok b1 = select b1 7 4 ==:. 0

let bad_operand at b1 bad_cur bad_b1 =
  at 1 Pe_host.h_rx_burst &: bad_cur
  |: (at 1 Pe_host.h_rd_level &: bad_cur)
  |: (at 4 Pe_host.h_wr_imem_lane &: bad_b1)
  |: (at 2 Pe_host.h_rd_imem_lane &: bad_b1)
  |: (at 2 Pe_host.h_buf_cfg &: ~:(buf_ok b1))
