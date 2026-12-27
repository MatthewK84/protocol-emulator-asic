(* Host loader byte FSM. Split across helpers to stay within 60 lines. *)

open Hardcaml
open Signal

let run i spec cs_d byte_stb byte_in first_edge resp miso =
  let cs_fall = ~:(i.Host_loader_intf.I.cs_n) &: cs_d in
  let cs_rise = i.cs_n &: ~:cs_d in
  let active = ~:(i.cs_n) in
  let byte_idx = wire 3 -- "byte_idx" in
  let cmd = wire 8 -- "cmd" in
  let b1 = wire 8 -- "b1" in
  let b2 = wire 8 -- "b2" in
  let b3 = wire 8 -- "b3" in
  let b4 = wire 8 -- "b4" in
  let b5 = wire 8 -- "b5" in
  let sticky = wire 1 -- "sticky_fault" in
  let fire = byte_stb &: active in
  let at n op = fire &: (byte_idx ==:. n) &: (cmd ==:. op) in
  let imem = Host_loader_imem.request spec cs_fall at b1 b2 b3 byte_in in
  let take =
    Host_loader_burst.live_and_take i spec cs_fall fire first_edge byte_idx byte_in cmd b1
  in
  let flush = cs_rise &: Host_loader_burst.push_cmd cmd in
  Host_loader_fsm2.step i spec cs_fall fire at byte_in byte_idx cmd b1 b2 b3 b4 b5 sticky
    imem.wait_cnt resp;
  Host_loader_fsm3.outputs i spec fire byte_in byte_idx cmd b1 b2 b3 b4 b5 sticky imem take
    flush miso
