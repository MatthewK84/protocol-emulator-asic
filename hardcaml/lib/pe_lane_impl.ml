(* pe_lane elaboration: submodules, writeback, npc, and sequential state. *)

open Hardcaml
open Signal

type st =
  { state : Signal.t
  ; pc : Signal.t
  ; pin_out : Signal.t
  ; pin_oe : Signal.t
  ; pin_prev : Signal.t
  ; jmp_pin : Signal.t
  ; delay_cnt : Signal.t
  ; fifo_pull : Signal.t
  ; wait_mode : Signal.t
  ; wait_pin : Signal.t
  ; wait_pol : Signal.t
  ; trig_id : Signal.t
  ; sync_wait : Signal.t
  ; sync_pin : Signal.t
  ; last_pin : Signal.t
  ; halted : Signal.t
  ; fault : Signal.t
  ; tmo : Signal.t
  ; ts_cap : Signal.t
  ; cutthru : Signal.t
  }

let wire_st () =
  { state = wire 3 -- "state"
  ; pc = wire 8 -- "pc"
  ; pin_out = wire 4 -- "pin_out"
  ; pin_oe = wire 4 -- "pin_oe"
  ; pin_prev = wire 4 -- "pin_prev"
  ; jmp_pin = wire 2 -- "jmp_pin"
  ; delay_cnt = wire 16 -- "delay_cnt"
  ; fifo_pull = wire 1 -- "fifo_is_pull"
  ; wait_mode = wire 2 -- "wait_mode"
  ; wait_pin = wire 2 -- "wait_pin"
  ; wait_pol = wire 1 -- "wait_pol"
  ; trig_id = wire 2 -- "trig_id"
  ; sync_wait = wire 1 -- "sync_wait_edge"
  ; sync_pin = wire 2 -- "sync_pin"
  ; last_pin = wire 1 -- "last_pin"
  ; halted = wire 1 -- "halted"
  ; fault = wire 1 -- "fault"
  ; tmo = wire 1 -- "tmo_flag"
  ; ts_cap = wire 16 -- "ts_cap"
  ; cutthru = wire 1 -- "cutthru"
  }

let assign_st s n =
  s.state <== n.state;
  s.pc <== n.pc;
  s.pin_out <== n.pin_out;
  s.pin_oe <== n.pin_oe;
  s.pin_prev <== n.pin_prev;
  s.jmp_pin <== n.jmp_pin;
  s.delay_cnt <== n.delay_cnt;
  s.fifo_pull <== n.fifo_pull;
  s.wait_mode <== n.wait_mode;
  s.wait_pin <== n.wait_pin;
  s.wait_pol <== n.wait_pol;
  s.trig_id <== n.trig_id;
  s.sync_wait <== n.sync_wait;
  s.sync_pin <== n.sync_pin;
  s.last_pin <== n.last_pin;
  s.halted <== n.halted;
  s.fault <== n.fault;
  s.tmo <== n.tmo;
  s.ts_cap <== n.ts_cap;
  s.cutthru <== n.cutthru

let mux2_st sel a b =
  { state = mux2 sel a.state b.state
  ; pc = mux2 sel a.pc b.pc
  ; pin_out = mux2 sel a.pin_out b.pin_out
  ; pin_oe = mux2 sel a.pin_oe b.pin_oe
  ; pin_prev = mux2 sel a.pin_prev b.pin_prev
  ; jmp_pin = mux2 sel a.jmp_pin b.jmp_pin
  ; delay_cnt = mux2 sel a.delay_cnt b.delay_cnt
  ; fifo_pull = mux2 sel a.fifo_pull b.fifo_pull
  ; wait_mode = mux2 sel a.wait_mode b.wait_mode
  ; wait_pin = mux2 sel a.wait_pin b.wait_pin
  ; wait_pol = mux2 sel a.wait_pol b.wait_pol
  ; trig_id = mux2 sel a.trig_id b.trig_id
  ; sync_wait = mux2 sel a.sync_wait b.sync_wait
  ; sync_pin = mux2 sel a.sync_pin b.sync_pin
  ; last_pin = mux2 sel a.last_pin b.last_pin
  ; halted = mux2 sel a.halted b.halted
  ; fault = mux2 sel a.fault b.fault
  ; tmo = mux2 sel a.tmo b.tmo
  ; ts_cap = mux2 sel a.ts_cap b.ts_cap
  ; cutthru = mux2 sel a.cutthru b.cutthru
  }

let field f xs = Stdlib.List.map f xs

let mux_st sel xs =
  { state = mux sel (field (fun s -> s.state) xs)
  ; pc = mux sel (field (fun s -> s.pc) xs)
  ; pin_out = mux sel (field (fun s -> s.pin_out) xs)
  ; pin_oe = mux sel (field (fun s -> s.pin_oe) xs)
  ; pin_prev = mux sel (field (fun s -> s.pin_prev) xs)
  ; jmp_pin = mux sel (field (fun s -> s.jmp_pin) xs)
  ; delay_cnt = mux sel (field (fun s -> s.delay_cnt) xs)
  ; fifo_pull = mux sel (field (fun s -> s.fifo_pull) xs)
  ; wait_mode = mux sel (field (fun s -> s.wait_mode) xs)
  ; wait_pin = mux sel (field (fun s -> s.wait_pin) xs)
  ; wait_pol = mux sel (field (fun s -> s.wait_pol) xs)
  ; trig_id = mux sel (field (fun s -> s.trig_id) xs)
  ; sync_wait = mux sel (field (fun s -> s.sync_wait) xs)
  ; sync_pin = mux sel (field (fun s -> s.sync_pin) xs)
  ; last_pin = mux sel (field (fun s -> s.last_pin) xs)
  ; halted = mux sel (field (fun s -> s.halted) xs)
  ; fault = mux sel (field (fun s -> s.fault) xs)
  ; tmo = mux sel (field (fun s -> s.tmo) xs)
  ; ts_cap = mux sel (field (fun s -> s.ts_cap) xs)
  ; cutthru = mux sel (field (fun s -> s.cutthru) xs)
  }

let reset_st reset_pc =
  { state = Pe_util.u Pe_isa.st_halt 3
  ; pc = reset_pc
  ; pin_out = zero 4
  ; pin_oe = zero 4
  ; pin_prev = zero 4
  ; jmp_pin = zero 2
  ; delay_cnt = zero 16
  ; fifo_pull = gnd
  ; wait_mode = zero 2
  ; wait_pin = zero 2
  ; wait_pol = gnd
  ; trig_id = zero 2
  ; sync_wait = gnd
  ; sync_pin = zero 2
  ; last_pin = gnd
  ; halted = vdd
  ; fault = gnd
  ; tmo = gnd
  ; ts_cap = zero 16
  ; cutthru = gnd
  }
