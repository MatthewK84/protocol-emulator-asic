(* Register-file writeback matching pe_lane.v combinational rf always. *)

open Hardcaml
open Signal

type wb =
  { we : Signal.t
  ; waddr : Signal.t
  ; wdata : Signal.t
  }

let wb0 = { we = gnd; waddr = zero 3; wdata = zero 8 }

let wb_fifo_pull tx_rdata = { we = vdd; waddr = Pe_util.u Pe_isa.reg_osr 3; wdata = tx_rdata }

let mux2_wb sel a b =
  { we = mux2 sel a.we b.we
  ; waddr = mux2 sel a.waddr b.waddr
  ; wdata = mux2 sel a.wdata b.wdata
  }

let mux_wb sel xs =
  { we = mux sel (Stdlib.List.map (fun w -> w.we) xs)
  ; waddr = mux sel (Stdlib.List.map (fun w -> w.waddr) xs)
  ; wdata = mux sel (Stdlib.List.map (fun w -> w.wdata) xs)
  }

let wb_exec opcode f_rrr f_sss f_bit osr isr pin_sel rf_rdata rf_rdata2 alu_r
    instr tx_empty tx_rdata crc_out es_nrzi es_stuff es_man es_maj status fifo =
  let crc_mode = select instr 10 9 in
  let get_sel = select instr 7 5 in
  let sync_mode = f_rrr in
  mux_wb opcode
    [ wb0
    ; wb0
    ; { we = vdd; waddr = Pe_util.u Pe_isa.reg_osr 3; wdata = Pe_lane_comb.pin_shift osr f_bit }
    ; wb0
    ; { we = vdd
      ; waddr = Pe_util.u Pe_isa.reg_isr 3
      ; wdata = Pe_lane_comb.isr_shift isr pin_sel f_bit
      }
    ; wb0
    ; wb0
    ; { we = vdd; waddr = f_rrr; wdata = select instr 7 0 }
    ; { we = vdd; waddr = f_rrr; wdata = rf_rdata2 }
    ; { we = vdd; waddr = f_sss; wdata = alu_r }
    ; wb0
    ; { we = vdd; waddr = f_rrr; wdata = rf_rdata -:. 1 }
    ; mux2_wb (bit instr 10 &: ~:tx_empty) (wb_fifo_pull tx_rdata) wb0
    ; wb0
    ; mux2_wb (crc_mode ==:. Pe_isa.crc_read)
        { we = vdd; waddr = Pe_util.u Pe_isa.reg_acc 3; wdata = select crc_out 7 0 }
        wb0
    ; wb0
    ; mux2_wb
        ((sync_mode <>:. Pe_isa.sync_rst) &: (sync_mode <>:. Pe_isa.sync_edge))
        { we = vdd
        ; waddr = Pe_util.u Pe_isa.reg_acc 3
        ; wdata = Pe_lane_comb.sync_acc sync_mode es_nrzi es_stuff es_man es_maj
        }
        wb0
    ; wb0
    ; wb0
    ; { we = vdd
      ; waddr = f_rrr
      ; wdata = Pe_lane_comb.get_data get_sel status (zero 16) crc_out fifo
      }
    ; wb0
    ; wb0
    ; wb0
    ; wb0
    ; wb0
    ; wb0
    ; wb0
    ; wb0
    ; wb0
    ; wb0
    ; wb0
    ; wb0
    ]

let wb_exec_ts opcode f_rrr f_sss f_bit osr isr pin_sel rf_rdata rf_rdata2 alu_r
    instr tx_empty tx_rdata crc_out es_nrzi es_stuff es_man es_maj status ts fifo =
  let base =
    wb_exec opcode f_rrr f_sss f_bit osr isr pin_sel rf_rdata rf_rdata2 alu_r instr
      tx_empty tx_rdata crc_out es_nrzi es_stuff es_man es_maj status fifo
  in
  let get_sel = select instr 7 5 in
  mux2_wb (opcode ==:. Pe_isa.op_get)
    { we = vdd
    ; waddr = f_rrr
    ; wdata = Pe_lane_comb.get_data get_sel status ts crc_out fifo
    }
    base

let wb_value active state fifo_pull tx_empty tx_rdata illegal delay_bad opcode
    exec_wb =
  mux2_wb (~:active) wb0
    (mux2_wb (state ==:. Pe_isa.st_fifo &: fifo_pull &: ~:tx_empty)
       (wb_fifo_pull tx_rdata)
       (mux2_wb
          (state ==:. Pe_isa.st_exec &: ~:illegal &: ~:delay_bad)
          exec_wb wb0))
