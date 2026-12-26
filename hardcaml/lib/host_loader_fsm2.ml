(* Host loader byte index, payload capture, and sticky fault. *)

open Hardcaml
open Signal

let step i spec cs_fall active byte_stb byte_in byte_idx cmd b1 b2 b3 b4 b5 sticky
    rd_wait resp imem_we imem_addr imem_wdata =
  let fire = byte_stb &: active in
  let idx0 = fire &: (byte_idx ==:. 0) in
  let idxn = fire &: (byte_idx <>:. 0) in
  byte_idx
  <== reg spec ~enable:vdd
        (mux2 cs_fall (zero 3)
           (mux2 idx0 (Pe_util.u 1 3)
              (mux2 (idxn &: (byte_idx <>:. 7)) (byte_idx +:. 1) byte_idx)));
  cmd <== reg spec ~enable:vdd (mux2 idx0 byte_in cmd);
  b1 <== reg spec ~enable:vdd (mux2 (idxn &: (byte_idx ==:. 1)) byte_in b1);
  b2 <== reg spec ~enable:vdd (mux2 (idxn &: (byte_idx ==:. 2)) byte_in b2);
  b3 <== reg spec ~enable:vdd (mux2 (idxn &: (byte_idx ==:. 3)) byte_in b3);
  b4 <== reg spec ~enable:vdd (mux2 (idxn &: (byte_idx ==:. 4)) byte_in b4);
  b5 <== reg spec ~enable:vdd (mux2 (idxn &: (byte_idx >=:. 5)) byte_in b5);
  let ill0 = idx0 &: ~:(Host_loader_cmd.legal byte_in) in
  let ill7 = idxn &: (byte_idx ==:. 7) in
  sticky <== reg spec ~enable:vdd (sticky |: ill0 |: ill7);
  rd_wait
  <== reg spec ~enable:vdd
        (mux2 cs_fall (zero 2)
           (mux2 (rd_wait <>:. 0) (rd_wait -:. 1)
              (mux2 ((cmd ==:. Pe_host.h_rd_imem) &: idxn &: (byte_idx ==:. 1))
                 (Pe_util.u 2 2) rd_wait)));
  imem_addr
  <== reg spec ~enable:vdd
        (mux2 ((cmd ==:. Pe_host.h_rd_imem) &: idxn &: (byte_idx ==:. 1)) byte_in
           (mux2 ((cmd ==:. Pe_host.h_wr_imem) &: idxn &: (byte_idx ==:. 3)) b1 imem_addr));
  imem_wdata
  <== reg spec ~enable:vdd
        (mux2 ((cmd ==:. Pe_host.h_wr_imem) &: idxn &: (byte_idx ==:. 3)) (b2 @: byte_in)
           imem_wdata);
  imem_we
  <== reg spec ~enable:vdd ((cmd ==:. Pe_host.h_wr_imem) &: idxn &: (byte_idx ==:. 3));
  resp
  <== reg spec ~enable:vdd
        (Host_loader_fsm4.resp_next i cs_fall fire idx0 idxn byte_idx byte_in cmd b1 b2
           rd_wait resp)
