(* Host loader bit/byte shift engines. *)

open Hardcaml
open Signal

let rx_engine clk rst_n sck sck_d cs_n mosi =
  let spec = Pe_util.spec clk rst_n in
  let active = ~:cs_n in
  let sck_rise = sck &: ~:sck_d in
  let bit_cnt = wire 3 -- "bit_cnt" in
  let rx_shift = wire 8 -- "rx_shift" in
  let byte_stb = wire 1 -- "byte_stb" in
  let byte_in = wire 8 -- "byte_in" in
  let next_shift = concat_msb [ select rx_shift 6 0; mosi ] in
  let last = bit_cnt ==:. 7 in
  bit_cnt
  <== reg spec ~enable:vdd
        (mux2 (~:active) (zero 3) (mux2 sck_rise (mux2 last (zero 3) (bit_cnt +:. 1)) bit_cnt));
  rx_shift
  <== reg spec ~enable:vdd (mux2 (~:active) (zero 8) (mux2 sck_rise next_shift rx_shift));
  byte_stb <== reg spec ~enable:vdd (active &: sck_rise &: last);
  byte_in <== reg spec ~enable:vdd (mux2 (active &: sck_rise &: last) next_shift byte_in);
  let first_edge = active &: sck_rise &: (bit_cnt ==:. 0) in
  byte_stb, byte_in, first_edge

let tx_engine clk rst_n sck sck_d cs_n cs_d byte_stb resp =
  let spec = Pe_util.spec clk rst_n in
  let active = ~:cs_n in
  let sck_fall = ~:sck &: sck_d in
  let cs_fall = ~:cs_n &: cs_d in
  let miso = wire 1 -- "miso" in
  let tx_shift = wire 8 -- "tx_shift" in
  let load_resp = wire 1 -- "load_resp" in
  let load_now = load_resp &: sck_fall in
  miso
  <== reg spec ~enable:vdd
        (mux2 (~:active) gnd
           (mux2 cs_fall gnd (mux2 sck_fall (mux2 load_resp (bit resp 7) (bit tx_shift 7)) miso)));
  tx_shift
  <== reg spec ~enable:vdd
        (mux2 (~:active) (zero 8)
           (mux2 cs_fall (zero 8)
              (mux2 sck_fall
                 (mux2 load_resp ((select resp 6 0) @: gnd) ((select tx_shift 6 0) @: gnd))
                 tx_shift)));
  load_resp
  <== reg spec ~enable:vdd
        (mux2 (~:active) gnd (mux2 load_now gnd (mux2 byte_stb vdd load_resp)));
  miso
