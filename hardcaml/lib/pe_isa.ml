(* Typed ISA constants matching src/pe_isa.vh. Keep lockstep with the RTL. *)

let op_nop = 0x00
let op_set = 0x01
let op_out = 0x02
let op_oe = 0x03
let op_in = 0x04
let op_wait = 0x05
let op_delay = 0x06
let op_ldi = 0x07
let op_mov = 0x08
let op_alu = 0x09
let op_jmp = 0x0A
let op_djnz = 0x0B
let op_fifo = 0x0C
let op_trig = 0x0D
let op_crc = 0x0E
let op_tscap = 0x0F
let op_sync = 0x10
let op_halt = 0x11
let op_cfg = 0x12
let op_get = 0x13
let op_max = 0x13

let reg_acc = 0
let reg_x = 1
let reg_y = 2
let reg_osr = 3
let reg_isr = 4
let reg_cnt = 5
let reg_wdl = 6
let reg_wdh = 7

let alu_shl = 0
let alu_shr = 1
let alu_and = 2
let alu_or = 3
let alu_xor = 4
let alu_add = 5
let alu_sub = 6
let alu_not = 7

let jmp_al = 0
let jmp_z = 1
let jmp_nz = 2
let jmp_pin = 3
let jmp_npin = 4
let jmp_tmo = 5
let jmp_ntmo = 6
let jmp_txne = 7

let wait_lvl = 0
let wait_rise = 1
let wait_fall = 2
let wait_edge = 3

let crc_init = 0
let crc_step_acc = 1
let crc_step_pin = 2
let crc_read = 3

let sync_rst = 0
let sync_edge = 1
let sync_nrzi = 2
let sync_stuf = 3
let sync_man = 4
let sync_maj = 5

let get_status = 0
let get_tsl = 1
let get_tsh = 2
let get_crc0 = 3
let get_crc1 = 4
let get_crc2 = 5
let get_crc3 = 6
let get_fifost = 7

let cfg_shiftdir = 0
let cfg_jmppin = 1
let cfg_cutthru = 2

let imem_depth = 255
let imem_words = 256
let fifo_depth = 4

let st_halt = 0
let st_exec = 1
let st_delay = 2
let st_wait = 3
let st_fifo = 4
let st_trig = 5
let st_sync = 6

let opcode_of word = (word lsr 11) land 0x1F
let payload_of word = word land 0x7FF

let encode op payload =
  if op < 0 || op > op_max then invalid_arg "opcode";
  if payload < 0 || payload > 0x7FF then invalid_arg "payload";
  (op lsl 11) lor payload
