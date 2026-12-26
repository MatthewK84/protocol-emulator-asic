(* Single-cycle pulse outputs: FIFO, trigger, CRC, watchdog, edge clear. *)

open Hardcaml
open Signal

type p =
  { tx_pop : Signal.t
  ; rx_push : Signal.t
  ; rx_wdata : Signal.t
  ; trig_set : Signal.t
  ; trig_clr : Signal.t
  ; crc_init : Signal.t
  ; crc_step : Signal.t
  ; crc_bit : Signal.t
  ; edge_clear : Signal.t
  ; wd_load : Signal.t
  ; wd_tick : Signal.t
  }

let p0 =
  { tx_pop = gnd
  ; rx_push = gnd
  ; rx_wdata = zero 8
  ; trig_set = zero 4
  ; trig_clr = zero 4
  ; crc_init = gnd
  ; crc_step = gnd
  ; crc_bit = gnd
  ; edge_clear = gnd
  ; wd_load = gnd
  ; wd_tick = gnd
  }

let mux2_p sel a b =
  { tx_pop = mux2 sel a.tx_pop b.tx_pop
  ; rx_push = mux2 sel a.rx_push b.rx_push
  ; rx_wdata = mux2 sel a.rx_wdata b.rx_wdata
  ; trig_set = mux2 sel a.trig_set b.trig_set
  ; trig_clr = mux2 sel a.trig_clr b.trig_clr
  ; crc_init = mux2 sel a.crc_init b.crc_init
  ; crc_step = mux2 sel a.crc_step b.crc_step
  ; crc_bit = mux2 sel a.crc_bit b.crc_bit
  ; edge_clear = mux2 sel a.edge_clear b.edge_clear
  ; wd_load = mux2 sel a.wd_load b.wd_load
  ; wd_tick = mux2 sel a.wd_tick b.wd_tick
  }

let fifo_pulses pull tx_empty rx_full isr =
  { p0 with
    tx_pop = pull &: ~:tx_empty
  ; rx_push = ~:pull &: ~:rx_full
  ; rx_wdata = isr
  }

let trig_pulses instr =
  let id = select instr 9 8 in
  let clr = bit instr 7 in
  let oh = binary_to_onehot id in
  mux2_p (bit instr 10) p0
    { p0 with trig_set = mux2 clr (zero 4) oh; trig_clr = mux2 clr oh (zero 4) }

let crc_pulses instr acc pin_in =
  let mode = select instr 10 9 in
  let pin = Pe_util.pin4 pin_in (select instr 8 7) in
  { p0 with
    crc_init = mode ==:. Pe_isa.crc_init
  ; crc_step = (mode ==:. Pe_isa.crc_step_acc) |: (mode ==:. Pe_isa.crc_step_pin)
  ; crc_bit = mux2 (mode ==:. Pe_isa.crc_step_pin) pin (bit acc 0)
  }

let stall_tick = { p0 with wd_tick = vdd }

let load_wd = { p0 with wd_load = vdd }
