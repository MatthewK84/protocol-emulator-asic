(* Pack pe_core Tiny Tapeout outputs. *)

open Hardcaml
open Signal

let pack (i : _ Pe_core_intf.I.t) l0 l1 rx0 rx1 trig cycle_cnt h =
  { Pe_core_intf.O.uo_out =
      Pe_core_out.uo i.ena h.Host_loader_intf.O.miso h.ready l0.Pe_lane_intf.O.halted
        l1.Pe_lane_intf.O.halted rx0.Pe_fifo.O.empty rx1.Pe_fifo.O.empty
        trig.Pe_trig.O.any_trig cycle_cnt
  ; uio_out = Pe_core_out.uio i.ena l1.Pe_lane_intf.O.pin_out l0.Pe_lane_intf.O.pin_out
  ; uio_oe = Pe_core_out.oe i.ena l1.Pe_lane_intf.O.pin_oe l0.Pe_lane_intf.O.pin_oe
  }
