(* Packet buffers between the host and the FIFOs, matching src/pe_core.v. *)

open Hardcaml
open Signal

(* Host strobes that arrive after the FIFOs are built. *)
type host =
  { imem_rsel : Signal.t
  ; tx_flush : Signal.t
  ; cfg_we : Signal.t
  ; ctrl : Signal.t
  ; start : Signal.t
  }

let host_wires () =
  { imem_rsel = wire 1; tx_flush = wire 1; cfg_we = wire 1; ctrl = wire 4; start = wire 8 }

let connect (w : host) (h : _ Host_loader_intf.O.t) =
  w.imem_rsel <== h.imem_rsel;
  w.tx_flush <== h.tx_flush;
  w.cfg_we <== h.buf_cfg_we;
  w.ctrl <== h.buf_ctrl;
  w.start <== h.buf_start

(* What the host sees: the buffer when one is in the path, else the FIFO. *)
type view =
  { host : host
  ; tx_full : Signal.t array
  ; rx_empty : Signal.t array
  ; rx_data : Signal.t array
  ; tx_level : Signal.t
  ; rx_level : Signal.t
  ; dbg_cfg : Signal.t
  ; dbg_tx : Signal.t
  ; dbg_rx : Signal.t
  }

(* What the FIFOs get on their host side, one entry per lane. *)
type feed =
  { push : Signal.t array
  ; din : Signal.t array
  ; pop : Signal.t array
  }

type cfg =
  { tx_on : Signal.t
  ; tx_lane : Signal.t
  ; rx_on : Signal.t
  ; rx_lane : Signal.t
  ; start_level : Signal.t
  ; clear : Signal.t
  }

let settings spec (h : host) =
  let kept next = reg_fb spec ~width:(width next) ~f:(fun old -> mux2 h.cfg_we next old) in
  { tx_on = kept (bit h.ctrl 0)
  ; tx_lane = kept (bit h.ctrl 1)
  ; rx_on = kept (bit h.ctrl 2)
  ; rx_lane = kept (bit h.ctrl 3)
  ; start_level = kept h.start
  ; clear = reg spec ~enable:vdd h.cfg_we
  }

(* Sticky: the RX buffer and its FIFO were both full, so the lane stalls or loses a byte. *)
let filled_flag spec (h : host) cfg ~in_ready ~fifo_full =
  let now = cfg.rx_on &: ~:in_ready &: ~:(cfg.clear) &: fifo_full in
  reg_fb spec ~width:1 ~f:(fun old -> mux2 h.cfg_we gnd (old |: now))

let lanes f = Array.init 2 f
let serves on lane n = on &: (lane ==:. n)
let pick lane (values : Signal.t array) = mux2 lane values.(1) values.(0)

let tx_buffer scope clk rst (h : host) cfg ~push ~lane ~data ~full =
  Pe_pktbuf.create_dbg ~name:"txb" scope
    { Pe_pktbuf.I.clk
    ; rst_n = rst
    ; clear = cfg.clear
    ; enable = cfg.tx_on
    ; start_level = cfg.start_level
    ; flush = h.tx_flush
    ; in_valid = push &: (lane ==: cfg.tx_lane)
    ; in_data = data
    ; out_ready = ~:(pick cfg.tx_lane full)
    }

let rx_buffer scope clk rst cfg ~pop ~lane ~empty ~data =
  Pe_pktbuf.create_dbg ~name:"rxb" scope
    { Pe_pktbuf.I.clk
    ; rst_n = rst
    ; clear = cfg.clear
    ; enable = cfg.rx_on
    ; start_level = zero 8
    ; flush = gnd
    ; in_valid = ~:(pick cfg.rx_lane empty)
    ; in_data = pick cfg.rx_lane data
    ; out_ready = pop &: (lane ==: cfg.rx_lane)
    }

let create scope clk rst (host : host) ~tx_push ~tx_lane ~tx_data ~rx_pop ~rx_lane
    ~(tx : Signal.t Pe_fifo.O.t array) ~(rx : Signal.t Pe_fifo.O.t array) =
  let spec = Pe_util.spec clk rst in
  let cfg = settings spec host in
  let full = Array.map (fun f -> f.Pe_fifo.O.full) tx in
  let empty = Array.map (fun f -> f.Pe_fifo.O.empty) rx in
  let data = Array.map (fun f -> f.Pe_fifo.O.dout) rx in
  let t, dbg_tx = tx_buffer scope clk rst host cfg ~push:tx_push ~lane:tx_lane ~data:tx_data ~full in
  let r, dbg_rx = rx_buffer scope clk rst cfg ~pop:rx_pop ~lane:rx_lane ~empty ~data in
  let fifo_full = mux2 cfg.rx_lane rx.(1).full rx.(0).full in
  let filled = filled_flag spec host cfg ~in_ready:r.in_ready ~fifo_full in
  let by_tx n = mux2 (serves cfg.tx_on cfg.tx_lane n) in
  let by_rx n = mux2 (serves cfg.rx_on cfg.rx_lane n) in
  let feed =
    { push = lanes (fun n -> by_tx n (t.out_valid &: ~:(full.(n))) (tx_push &: (tx_lane ==:. n)))
    ; din = lanes (fun n -> by_tx n t.out_data tx_data)
    ; pop = lanes (fun n -> by_rx n r.in_ready (rx_pop &: (rx_lane ==:. n)))
    }
  in
  let view =
    { host
    ; tx_full = lanes (fun n -> by_tx n ~:(t.in_ready) full.(n))
    ; rx_empty = lanes (fun n -> by_rx n ~:(r.out_valid) empty.(n))
    ; rx_data = lanes (fun n -> by_rx n r.out_data data.(n))
    ; tx_level = t.level
    ; rx_level = filled @: r.level
    ; dbg_cfg =
        concat_msb
          [ filled; cfg.clear; cfg.rx_lane; cfg.rx_on; cfg.tx_lane; cfg.tx_on; cfg.start_level ]
    ; dbg_tx
    ; dbg_rx
    }
  in
  feed, view
