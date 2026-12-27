(* Host loader sequential command engine. *)

open Hardcaml
open Signal

let create scope (i : _ Host_loader_intf.I.t) : _ Host_loader_intf.O.t =
  ignore scope;
  let spec = Pe_util.spec i.clk i.rst_n in
  let spec_cs = Pe_util.spec_clear_to i.clk (~:(i.rst_n)) vdd in
  let sck_d = reg spec ~enable:vdd i.sck -- "sck_d" in
  let cs_d = reg spec_cs ~enable:vdd i.cs_n -- "cs_d" in
  let byte_stb, byte_in, first_edge =
    Host_loader_shift.rx_engine i.clk i.rst_n i.sck sck_d i.cs_n i.mosi
  in
  let resp = wire 8 -- "resp" in
  let miso =
    Host_loader_shift.tx_engine i.clk i.rst_n i.sck sck_d i.cs_n cs_d byte_stb resp
  in
  Host_loader_fsm.run i spec cs_d byte_stb byte_in first_edge resp miso

let hierarchical scope i =
  let module H = Hierarchy.In_scope (Host_loader_intf.I) (Host_loader_intf.O) in
  H.hierarchical ~scope ~name:"host_loader" create i
