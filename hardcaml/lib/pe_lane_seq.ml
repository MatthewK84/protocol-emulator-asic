(* Sequential next-state helpers for pe_lane stall and execute paths. *)

open Hardcaml
open Signal

let pulse_default =
  ( gnd, gnd, zero 8, zero 4, zero 4, gnd, gnd, gnd, gnd, gnd )

let stall_done pc = (Pe_util.u Pe_isa.st_exec 3, pc +:. 1)

let mux2_2 sel (a0, a1) (b0, b1) = (mux2 sel a0 b0, mux2 sel a1 b1)

let mux2_3 sel (a0, a1, a2) (b0, b1, b2) =
  (mux2 sel a0 b0, mux2 sel a1 b1, mux2 sel a2 b2)

let next_delay state pc delay_cnt =
  mux2_3 (delay_cnt <=:. 1)
    (Pe_util.u Pe_isa.st_exec 3, pc +:. 1, delay_cnt)
    (state, pc, delay_cnt -:. 1)

let next_wait wait_hit wd_exp pc state =
  mux2_2 (wait_hit |: wd_exp) (stall_done pc) (state, pc)

let next_fifo fifo_pull tx_empty rx_full wd_exp pc state =
  let ready = (fifo_pull &: ~:tx_empty) |: (~:fifo_pull &: ~:rx_full) in
  mux2_2 (ready |: wd_exp) (stall_done pc) (state, pc)

let next_trig trig_bit wd_exp pc state =
  mux2_2 (trig_bit |: wd_exp) (stall_done pc) (state, pc)

let next_sync sync_wait_edge es_any wd_exp pc state =
  mux2_2 ((~:sync_wait_edge |: es_any) |: wd_exp) (stall_done pc) (state, pc)

let tmo_on_stall hit wd_exp tmo =
  mux2 hit gnd (mux2 wd_exp vdd tmo)

let exec_illegal illegal delay_bad = illegal |: delay_bad
