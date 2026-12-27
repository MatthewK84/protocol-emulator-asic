(* Combinational helpers for one pin engine: delay, wait, jump, GET. *)

open Hardcaml
open Signal

let pin_shift osr msb = mux2 msb (sll osr 1) (srl osr 1)

let isr_shift isr pin msb =
  mux2 msb
    ((sll isr 1) |: uresize pin 8)
    ((srl isr 1) |: sll (uresize pin 8) 7)

let delay_value ins xv yv =
  let side = bit ins 10 in
  let mode = select ins 9 8 in
  let imm7 = select ins 6 0 in
  let imm8 = select ins 7 0 in
  let d_side = mux2 (imm7 ==:. 0) (Pe_util.u 128 16) (uresize imm7 16) in
  let d_imm = mux2 (imm8 ==:. 0) (Pe_util.u 256 16) (uresize imm8 16) in
  let d_x = mux2 (xv ==:. 0) (Pe_util.u 256 16) (uresize xv 16) in
  let yx = yv @: xv in
  let d_yx = mux2 (yx ==:. 0) (ones 16) yx in
  mux2 side d_side
    (mux mode [ d_imm; d_x; d_yx; Pe_util.u 1 16 ])

let delay_illegal ins =
  ~:(bit ins 10) &: (select ins 9 8 ==:. 3)

let wait_hit_imm instr pin_in pin_prev =
  let mode = select instr 10 9 in
  let pin = select instr 8 7 in
  let pol = bit instr 6 in
  let now = Pe_util.pin4 pin_in pin in
  let prev = Pe_util.pin4 pin_prev pin in
  mux mode
    [ now ==: pol
    ; now &: ~:prev
    ; ~:now &: prev
    ; now <>: prev
    ]

let wait_hit_st mode pin pol pin_in pin_prev =
  let now = Pe_util.pin4 pin_in pin in
  let prev = Pe_util.pin4 pin_prev pin in
  mux mode
    [ now ==: pol
    ; now &: ~:prev
    ; ~:now &: prev
    ; now <>: prev
    ]

let jmp_take cond acc pin tmo tx_empty =
  mux cond
    [ vdd
    ; acc ==:. 0
    ; acc <>:. 0
    ; pin
    ; ~:pin
    ; tmo
    ; ~:tmo
    ; ~:tx_empty
    ]

let status_byte fault last_pin rx_full rx_empty tx_full tx_empty tmo acc =
  fault @: last_pin @: rx_full @: rx_empty @: tx_full @: tx_empty @: tmo
  @: (acc ==:. 0)

let fifo_stat rx_level tx_level =
  gnd @: rx_level @: gnd @: tx_level

let get_data sel status ts crc fifo_stat =
  mux sel
    [ status
    ; select ts 7 0
    ; select ts 15 8
    ; select crc 7 0
    ; select crc 15 8
    ; select crc 23 16
    ; select crc 31 24
    ; fifo_stat
    ]

let sync_acc mode nrzi stuff man maj =
  mux mode
    [ zero 8
    ; zero 8
    ; uresize nrzi 8
    ; uresize (select stuff 1 0) 8
    ; uresize (select man 1 0) 8
    ; uresize maj 8
    ; uresize maj 8
    ; uresize maj 8
    ]
