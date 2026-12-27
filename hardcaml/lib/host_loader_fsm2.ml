(* Host loader byte index, payload capture, and sticky fault. *)

open Hardcaml
open Signal

let step i spec cs_fall fire at byte_in byte_idx cmd b1 b2 b3 b4 b5 sticky rd_wait resp =
  let idx0 = fire &: (byte_idx ==:. 0) in
  let idxn = fire &: (byte_idx <>:. 0) in
  let stay = (byte_idx ==:. 7) |: Host_loader_burst.hold_index cmd byte_idx in
  byte_idx
  <== reg spec ~enable:vdd
        (mux2 cs_fall (zero 3)
           (mux2 idx0 (Pe_util.u 1 3)
              (mux2 (idxn &: ~:stay) (byte_idx +:. 1) byte_idx)));
  cmd <== reg spec ~enable:vdd (mux2 cs_fall (zero 8) (mux2 idx0 byte_in cmd));
  b1 <== reg spec ~enable:vdd (mux2 (idxn &: (byte_idx ==:. 1)) byte_in b1);
  b2 <== reg spec ~enable:vdd (mux2 (idxn &: (byte_idx ==:. 2)) byte_in b2);
  b3 <== reg spec ~enable:vdd (mux2 (idxn &: (byte_idx ==:. 3)) byte_in b3);
  b4 <== reg spec ~enable:vdd (mux2 (idxn &: (byte_idx ==:. 4)) byte_in b4);
  b5 <== reg spec ~enable:vdd (mux2 (idxn &: (byte_idx >=:. 5)) byte_in b5);
  let ill0 = idx0 &: ~:(Host_loader_cmd.legal byte_in) in
  let ill7 = idxn &: (byte_idx ==:. 7) in
  let bad_cur = ~:(Host_loader_cmd.lane_ok byte_in) in
  let bad_b1 = ~:(Host_loader_cmd.lane_ok b1) in
  let tx_full = mux2 (bit b1 0) i.Host_loader_intf.I.tx_full1 i.tx_full0 in
  let bad_operand =
    at 3 Pe_host.h_wr_cfg &: ~:(Host_loader_cmd.cfg_ok b1 b2)
    |: ((at 2 Pe_host.h_tx_push |: at 2 Pe_host.h_tx_burst) &: (bad_b1 |: tx_full))
    |: Host_loader_burst.bad_operand at b1 bad_cur bad_b1
    |: (at 1 Pe_host.h_rx_pop &: bad_cur)
    |: (at 1 Pe_host.h_rd_ts &: bad_cur)
    |: (at 6 Pe_host.h_wr_crc &: ~:(Host_loader_cmd.crc_ok b1 b2))
    |: (at 2 Pe_host.h_wr_edge &: bad_b1)
  in
  sticky <== reg spec ~enable:vdd (sticky |: ill0 |: ill7 |: bad_operand);
  let level = Host_loader_burst.level i spec (at 1 Pe_host.h_rd_level) byte_in in
  resp
  <== reg spec ~enable:vdd
        (Host_loader_fsm4.resp_next i cs_fall fire idx0 at byte_idx byte_in cmd b1 rd_wait
           level resp)
