(* Pack pe_core Tiny Tapeout outputs and co-simulation debug taps. *)

open Hardcaml
open Signal

let pins (i : _ Pe_core_intf.I.t) l0 l1 rx0 rx1 trig cycle_cnt h =
  ( Pe_core_out.uo i.ena h.Host_loader_intf.O.miso h.ready l0.Pe_lane_intf.O.halted
      l1.Pe_lane_intf.O.halted rx0.Pe_fifo.O.empty rx1.Pe_fifo.O.empty
      trig.Pe_trig.O.any_trig cycle_cnt
  , Pe_core_out.uio i.ena l1.Pe_lane_intf.O.pin_out l0.Pe_lane_intf.O.pin_out
  , Pe_core_out.oe i.ena l1.Pe_lane_intf.O.pin_oe l0.Pe_lane_intf.O.pin_oe )

let pack (i : _ Pe_core_intf.I.t) l0 l1 rx0 rx1 trig cycle_cnt h =
  let uo_out, uio_out, uio_oe = pins i l0 l1 rx0 rx1 trig cycle_cnt h in
  { Pe_core_intf.O.uo_out; uio_out; uio_oe }

let pack_dbg (i : _ Pe_core_intf.I.t) imem l0 l1 tx0 tx1 rx0 rx1 trig cycle_cnt h =
  let uo_out, uio_out, uio_oe = pins i l0 l1 rx0 rx1 trig cycle_cnt h in
  { Pe_core_intf.Dbg.uo_out
  ; uio_out
  ; uio_oe
  ; pc0 = l0.Pe_lane_intf.O.pc
  ; pc1 = l1.Pe_lane_intf.O.pc
  ; regs0 = l0.dbg_regs
  ; regs1 = l1.dbg_regs
  ; tx0_lvl = tx0.Pe_fifo.O.level
  ; tx1_lvl = tx1.Pe_fifo.O.level
  ; rx0_lvl = rx0.Pe_fifo.O.level
  ; rx1_lvl = rx1.Pe_fifo.O.level
  ; crc0 = l0.dbg_crc
  ; crc1 = l1.dbg_crc
  ; wd0 = l0.dbg_wd
  ; wd1 = l1.dbg_wd
  ; trig = trig.Pe_trig.O.trig
  ; tset0 = l0.trig_set
  ; tclr0 = l0.trig_clr
  ; tset1 = l1.trig_set
  ; tclr1 = l1.trig_clr
  ; ins0 = imem.Pe_imem.O.rdata0
  ; ins1 = imem.rdata1
  }
