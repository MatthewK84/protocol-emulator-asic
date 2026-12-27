(* Host SPI command constants matching src/pe_host.vh. *)

let h_nop = 0x00
let h_id = 0x01
let h_wr_imem = 0x02
let h_rd_imem = 0x03
let h_wr_cfg = 0x04
let h_rd_stat = 0x05
let h_tx_push = 0x06
let h_rx_pop = 0x07
let h_start = 0x08
let h_halt = 0x09
let h_eng_rst = 0x0A
let h_rd_ts = 0x0B
let h_wr_crc = 0x0C
let h_wr_edge = 0x0D
let h_rd_fault = 0x0E
let h_tx_burst = 0x0F
let h_rx_burst = 0x10
let h_buf_cfg = 0x11
let h_rd_level = 0x12
let h_wr_imem_lane = 0x13
let h_rd_imem_lane = 0x14

let id_magic = 0xD2C2

let legal_cmd cmd =
  cmd = h_nop
  || cmd = h_id
  || cmd = h_wr_imem
  || cmd = h_rd_imem
  || cmd = h_wr_cfg
  || cmd = h_rd_stat
  || cmd = h_tx_push
  || cmd = h_rx_pop
  || cmd = h_start
  || cmd = h_halt
  || cmd = h_eng_rst
  || cmd = h_rd_ts
  || cmd = h_wr_crc
  || cmd = h_wr_edge
  || cmd = h_rd_fault
  || cmd = h_tx_burst
  || cmd = h_rx_burst
  || cmd = h_buf_cfg
  || cmd = h_rd_level
  || cmd = h_wr_imem_lane
  || cmd = h_rd_imem_lane
