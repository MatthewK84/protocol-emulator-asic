(* Host loader ports shared by elaboration modules. *)

module I = struct
  type 'a t =
    { clk : 'a
    ; rst_n : 'a
    ; sck : 'a
    ; cs_n : 'a
    ; mosi : 'a
    ; imem_rdata : 'a [@bits 16]
    ; tx_full0 : 'a
    ; tx_full1 : 'a
    ; rx_data0 : 'a [@bits 8]
    ; rx_data1 : 'a [@bits 8]
    ; rx_empty0 : 'a
    ; rx_empty1 : 'a
    ; status_byte : 'a [@bits 8]
    ; fault_byte : 'a [@bits 8]
    ; ts0 : 'a [@bits 16]
    ; ts1 : 'a [@bits 16]
    ; tx_level : 'a [@bits 11]
    ; rx_level : 'a [@bits 12]
    }
  [@@deriving sexp_of, hardcaml]
end

module O = struct
  type 'a t =
    { miso : 'a
    ; ready : 'a
    ; imem_we : 'a [@bits 2]
    ; imem_rsel : 'a
    ; imem_addr : 'a [@bits 8]
    ; imem_wdata : 'a [@bits 16]
    ; cfg_we : 'a
    ; cfg_lane : 'a
    ; cfg_idx : 'a [@bits 3]
    ; cfg_data : 'a [@bits 8]
    ; tx_push : 'a
    ; tx_lane : 'a
    ; tx_data : 'a [@bits 8]
    ; tx_flush : 'a
    ; buf_cfg_we : 'a
    ; buf_ctrl : 'a [@bits 4]
    ; buf_start : 'a [@bits 8]
    ; rx_pop : 'a
    ; rx_lane : 'a
    ; start_pulse : 'a
    ; halt_pulse : 'a
    ; eng_rst_pulse : 'a
    ; lane_mask : 'a [@bits 2]
    ; crc_we : 'a
    ; crc_lane : 'a
    ; crc_field : 'a [@bits 2]
    ; crc_word : 'a [@bits 32]
    ; edge_we : 'a
    ; edge_lane : 'a
    ; edge_cfg : 'a [@bits 8]
    ; sticky_fault : 'a
    }
  [@@deriving sexp_of, hardcaml]
end
