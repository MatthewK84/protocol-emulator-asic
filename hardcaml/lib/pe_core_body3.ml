(* Temporary pin outputs until lane wiring is completed. *)

open Hardcaml
open Signal

let finish _scope (i : _ Pe_core_intf.I.t) _rst _spec _run_en _fetch_valid _cycle_cnt
    _npc0 _npc1 host_o _imem =
  { Pe_core_intf.O.uo_out = uresize host_o.Host_loader_intf.O.miso 8
  ; uio_out = zero 8
  ; uio_oe = zero 8
  }
  |> fun o ->
  ignore i;
  o
