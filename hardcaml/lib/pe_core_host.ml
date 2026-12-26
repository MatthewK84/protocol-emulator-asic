(* Host loader instance with placeholder status until lanes are wired. *)

open Hardcaml
open Signal

let inst scope clk rst ui_sync =
  let o =
    Host_loader.hierarchical scope
      { Host_loader.I.clk
      ; rst_n = rst
      ; sck = bit ui_sync 0
      ; cs_n = bit ui_sync 1
      ; mosi = bit ui_sync 2
      ; imem_rdata = zero 16
      ; tx_full0 = gnd
      ; tx_full1 = gnd
      ; rx_data0 = zero 8
      ; rx_data1 = zero 8
      ; rx_empty0 = vdd
      ; rx_empty1 = vdd
      ; status_byte = zero 8
      ; fault_byte = zero 8
      ; ts0 = zero 16
      ; ts1 = zero 16
      }
  in
  ignore o;
  Host_loader.hierarchical scope
    { Host_loader.I.clk
    ; rst_n = rst
    ; sck = bit ui_sync 0
    ; cs_n = bit ui_sync 1
    ; mosi = bit ui_sync 2
    ; imem_rdata = zero 16
    ; tx_full0 = gnd
    ; tx_full1 = gnd
    ; rx_data0 = zero 8
    ; rx_data1 = zero 8
    ; rx_empty0 = vdd
    ; rx_empty1 = vdd
    ; status_byte = zero 8
    ; fault_byte = zero 8
    ; ts0 = zero 16
    ; ts1 = zero 16
    }
