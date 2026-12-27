(* Host loader response mux. *)

open Hardcaml
open Signal

let resp_next i cs_fall fire idx0 idxn byte_idx byte_in cmd b1 _b2 rd_wait resp =
  let r0 = Host_loader_cmd.resp0 byte_in i.Host_loader_intf.I.status_byte i.fault_byte in
  let rd1 = (rd_wait ==:. 1) in
  let id1 = fire &: idxn &: (cmd ==:. Pe_host.h_id) &: (byte_idx ==:. 1) in
  let rx1 = fire &: idxn &: (cmd ==:. Pe_host.h_rx_pop) &: (byte_idx ==:. 1) in
  let ts1 = fire &: idxn &: (cmd ==:. Pe_host.h_rd_ts) &: (byte_idx ==:. 1) in
  let ts2 = fire &: idxn &: (cmd ==:. Pe_host.h_rd_ts) &: (byte_idx ==:. 2) in
  let rdlo = fire &: idxn &: (cmd ==:. Pe_host.h_rd_imem) &: (byte_idx ==:. 2) in
  let lane_byte sel1 sel0 =
    mux2 (Host_loader_cmd.lane_ok byte_in) (mux2 (bit byte_in 0) sel1 sel0) (zero 8)
  in
  mux2 rd1 (select i.imem_rdata 15 8)
    (mux2 cs_fall (zero 8)
       (mux2 idx0 r0
          (mux2 id1 (Pe_util.u 0xC2 8)
             (mux2 rdlo (select i.imem_rdata 7 0)
                (mux2 rx1
                   (lane_byte
                      (mux2 i.rx_empty1 (zero 8) i.rx_data1)
                      (mux2 i.rx_empty0 (zero 8) i.rx_data0))
                   (mux2 ts1
                      (lane_byte (select i.ts1 15 8) (select i.ts0 15 8))
                      (mux2 ts2
                         (mux2 (bit b1 0) (select i.ts1 7 0) (select i.ts0 7 0))
                         (mux2 fire (zero 8) resp))))))))
