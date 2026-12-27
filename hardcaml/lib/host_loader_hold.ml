(* Held host-loader outputs. Match src/host_loader.v registered fields. *)

open Hardcaml
open Signal

let hold spec enable next width name =
  let prev = wire width -- name in
  prev <== reg spec ~enable:vdd (mux2 enable next prev);
  prev

let ready clk rst_n = reg (Pe_util.spec_clear_to clk (~:rst_n) vdd) ~enable:vdd vdd -- "ready"

let cfg spec fire b1 b2 byte_in =
  let lane = hold spec fire (bit b1 0) 1 "cfg_lane" in
  let idx = hold spec fire (select b2 2 0) 3 "cfg_idx" in
  let data = hold spec fire byte_in 8 "cfg_data" in
  lane, idx, data

let tx spec fire b1 byte_in =
  let lane = hold spec fire (bit b1 0) 1 "tx_lane" in
  let data = hold spec fire byte_in 8 "tx_data" in
  lane, data

let rx_lane spec fire take b1 byte_in =
  hold spec (fire |: take) (mux2 take (bit b1 0) (bit byte_in 0)) 1 "rx_lane"

let buf spec fire b1 byte_in =
  let ctrl = hold spec fire (select b1 3 0) 4 "buf_ctrl" in
  let start = hold spec fire byte_in 8 "buf_start" in
  ctrl, start

let mask spec fire byte_in = hold spec fire (select byte_in 1 0) 2 "lane_mask"

let crc spec fire b1 b2 b3 b4 b5 byte_in =
  let lane = hold spec fire (bit b1 0) 1 "crc_lane" in
  let field = hold spec fire (select b2 1 0) 2 "crc_field" in
  let word = hold spec fire (b3 @: b4 @: b5 @: byte_in) 32 "crc_word" in
  lane, field, word

let edge spec fire b1 byte_in =
  let lane = hold spec fire (bit b1 0) 1 "edge_lane" in
  let cfg = hold spec fire byte_in 8 "edge_cfg" in
  lane, cfg
