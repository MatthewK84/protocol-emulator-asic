(* Per-lane CRC and edge-sync configuration registers. *)

open Hardcaml
open Signal

let crc_regs clk rst we field word =
  let spec = Pe_util.spec clk rst in
  let spec_poly = Pe_util.spec_clear_to clk (~:rst) (Pe_util.u 0x8005 32) in
  let spec_init = Pe_util.spec_clear_to clk (~:rst) (Pe_util.u 0xFFFF 32) in
  let spec_w = Pe_util.spec_clear_to clk (~:rst) (Pe_util.u 16 6) in
  let poly = reg spec_poly ~enable:vdd (mux2 (we &: (field ==:. 0)) word (wire 32)) in
  ignore poly;
  let poly_w = wire 32 in
  let init_w = wire 32 in
  let xor_w = wire 32 in
  let wid_w = wire 6 in
  let refin = wire 1 in
  let refout = wire 1 in
  poly_w
  <== reg spec_poly ~enable:vdd (mux2 (we &: (field ==:. 0)) word poly_w);
  init_w
  <== reg spec_init ~enable:vdd (mux2 (we &: (field ==:. 1)) word init_w);
  xor_w <== reg spec ~enable:vdd (mux2 (we &: (field ==:. 2)) word xor_w);
  wid_w
  <== reg spec_w ~enable:vdd (mux2 (we &: (field ==:. 3)) (select word 5 0) wid_w);
  refin <== reg spec ~enable:vdd (mux2 (we &: (field ==:. 3)) (bit word 6) refin);
  refout <== reg spec ~enable:vdd (mux2 (we &: (field ==:. 3)) (bit word 7) refout);
  [| poly_w; init_w; xor_w; uresize wid_w 32; uresize refin 32; uresize refout 32 |],
  wid_w,
  refin,
  refout
