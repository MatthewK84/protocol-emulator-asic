(* Host loader byte FSM. Split across helpers to stay within 60 lines. *)

open Hardcaml
open Signal

let run i spec cs_d byte_stb byte_in resp miso =
  let cs_fall = ~:(i.Host_loader_intf.I.cs_n) &: cs_d in
  let active = ~:(i.cs_n) in
  let byte_idx = wire 3 -- "byte_idx" in
  let cmd = wire 8 -- "cmd" in
  let b1 = wire 8 -- "b1" in
  let b2 = wire 8 -- "b2" in
  let b3 = wire 8 -- "b3" in
  let b4 = wire 8 -- "b4" in
  let b5 = wire 8 -- "b5" in
  let sticky = wire 1 -- "sticky_fault" in
  let rd_wait = wire 2 -- "rd_imem_wait" in
  let imem_we = wire 1 in
  let imem_addr = wire 8 in
  let imem_wdata = wire 16 in
  Host_loader_fsm2.step i spec cs_fall active byte_stb byte_in byte_idx cmd b1 b2 b3 b4
    b5 sticky rd_wait resp imem_we imem_addr imem_wdata;
  Host_loader_fsm3.outputs i spec byte_stb byte_in byte_idx cmd b1 b2 b3 b4 b5 sticky
    imem_we imem_addr imem_wdata resp miso
