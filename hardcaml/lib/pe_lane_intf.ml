(* pe_lane ports. Shared so elaboration modules do not cycle with pe_lane. *)

open Hardcaml

module I = struct
  type 'a t =
    { clk : 'a
    ; rst_n : 'a
    ; run_en : 'a
    ; start : 'a
    ; halt_req : 'a
    ; eng_reset : 'a
    ; instr : 'a [@bits 16]
    ; pin_in : 'a [@bits 4]
    ; tx_empty : 'a
    ; tx_full : 'a
    ; tx_rdata : 'a [@bits 8]
    ; rx_empty : 'a
    ; rx_full : 'a
    ; tx_level : 'a [@bits 3]
    ; rx_level : 'a [@bits 3]
    ; trig_in : 'a [@bits 4]
    ; cycle_cnt : 'a [@bits 16]
    ; crc_poly : 'a [@bits 32]
    ; crc_init : 'a [@bits 32]
    ; crc_xor : 'a [@bits 32]
    ; crc_width : 'a [@bits 6]
    ; crc_refin : 'a
    ; crc_refout : 'a
    ; edge_cfg : 'a [@bits 8]
    ; cfg_we : 'a
    ; cfg_idx : 'a [@bits 3]
    ; cfg_data : 'a [@bits 8]
    }
  [@@deriving sexp_of, hardcaml]
end

module O = struct
  type 'a t =
    { pc : 'a [@bits 8]
    ; npc : 'a [@bits 8]
    ; pin_out : 'a [@bits 4]
    ; pin_oe : 'a [@bits 4]
    ; tx_pop : 'a
    ; rx_push : 'a
    ; rx_wdata : 'a [@bits 8]
    ; trig_set : 'a [@bits 4]
    ; trig_clr : 'a [@bits 4]
    ; halted : 'a
    ; fault : 'a
    ; tmo_flag : 'a
    ; ts_cap : 'a [@bits 16]
    ; cutthru : 'a
    ; fifo_stall : 'a
    ; dbg_regs : 'a [@bits 64]
    ; dbg_crc : 'a [@bits 32]
    ; dbg_wd : 'a [@bits 17]
    }
  [@@deriving sexp_of, hardcaml]
end

let local_rst_n rst_n eng_reset = Signal.(rst_n &: ~:eng_reset)

let active local_rst_n halted run_en halt_req start =
  Signal.(local_rst_n &: ~:halted &: run_en &: ~:halt_req &: ~:start)
