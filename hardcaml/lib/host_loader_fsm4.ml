(* Host loader response mux. *)

open Hardcaml
open Signal

let resp_next i cs_fall fire idx0 at byte_idx byte_in cmd b1 rd_wait (level_hi, level_lo)
    resp =
  let open Host_loader_intf.I in
  let r0 = Host_loader_cmd.resp0 byte_in i.status_byte i.fault_byte in
  let _, popped = Host_loader_burst.pop_byte i byte_idx byte_in b1 in
  let lane_ok = Host_loader_cmd.lane_ok byte_in in
  let ts_hi = mux2 (bit byte_in 0) (select i.ts1 15 8) (select i.ts0 15 8) in
  let ts_lo = mux2 (bit b1 0) (select i.ts1 7 0) (select i.ts0 7 0) in
  let rd_low = at 2 Pe_host.h_rd_imem |: at 3 Pe_host.h_rd_imem_lane in
  let pops =
    at 1 Pe_host.h_rx_pop &: lane_ok
    |: Host_loader_burst.rx_load fire byte_idx byte_in cmd b1
  in
  priority_select_with_default
    [ { With_valid.valid = rd_wait ==:. 1; value = select i.imem_rdata 15 8 }
    ; { valid = cs_fall; value = zero 8 }
    ; { valid = idx0; value = r0 }
    ; { valid = at 1 Pe_host.h_id; value = Pe_util.u 0xC2 8 }
    ; { valid = rd_low; value = select i.imem_rdata 7 0 }
    ; { valid = pops; value = popped }
    ; { valid = at 1 Pe_host.h_rd_ts &: lane_ok; value = ts_hi }
    ; { valid = at 2 Pe_host.h_rd_ts; value = ts_lo }
    ; { valid = at 1 Pe_host.h_rd_level; value = level_hi }
    ; { valid = at 2 Pe_host.h_rd_level; value = level_lo }
    ; { valid = fire; value = zero 8 }
    ]
    ~default:resp
