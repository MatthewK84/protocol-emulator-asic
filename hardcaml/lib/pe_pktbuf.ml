(* Packet buffer matching src/pe_pktbuf.v: a 1536-byte queue in three banks of 256 words,
   plus one output byte in a register. *)

open Hardcaml
open Signal

module I = struct
  type 'a t =
    { clk : 'a
    ; rst_n : 'a
    ; clear : 'a
    ; enable : 'a
    ; start_level : 'a [@bits 8]
    ; flush : 'a
    ; in_valid : 'a
    ; in_data : 'a [@bits 8]
    ; out_ready : 'a
    }
  [@@deriving sexp_of, hardcaml]
end

module O = struct
  type 'a t =
    { in_ready : 'a
    ; out_valid : 'a
    ; out_data : 'a [@bits 8]
    ; level : 'a [@bits 11]
    }
  [@@deriving sexp_of, hardcaml]
end

let bytes = 1536
let dbg_width = 22

(* The queue moves through the memories in address order and wraps after the last byte. *)
let next_ptr ptr = mux2 (ptr ==:. (bytes - 1)) (zero 11) (ptr +:. 1)

(* One byte column of one bank: written alone, read with its neighbor. *)
let column name clk ~word ~write ~data ~read =
  (Ram.create ~name ~collision_mode:Ram.Collision_mode.Read_before_write ~size:256
     ~write_ports:
       [| { Write_port.write_clock = clk
          ; write_address = word
          ; write_enable = write
          ; write_data = data
          }
       |]
     ~read_ports:
       [| { Read_port.read_clock = clk; read_address = word; read_enable = read } |]
     ()).(0)

(* The byte read one clock ago. The bank and byte it came from are kept with it. *)
let memory name (i : _ I.t) spec ~write ~read ~wr_ptr ~rd_ptr =
  let ptr = mux2 write wr_ptr rd_ptr in
  let word = select ptr 8 1 in
  let bank n =
    let here = select ptr 10 9 ==:. n in
    let half tag odd =
      let write = write &: here &: (bit wr_ptr 0 ==:. odd) in
      column (Printf.sprintf "%s_sram%d_%s" name n tag) i.clk ~word ~write ~data:i.in_data
        ~read:(read &: here)
    in
    let low = half "b0" 0 in
    let high = half "b1" 1 in
    low, high
  in
  let banks = List.init 3 bank in
  let kept next = reg_fb spec ~width:(width next) ~f:(fun old -> mux2 read next old) in
  let rd_bank = kept (select rd_ptr 10 9) in
  let rd_byte = kept (bit rd_ptr 0) in
  mux2 rd_byte (mux rd_bank (List.map snd banks)) (mux rd_bank (List.map fst banks))

let create_dbg ?(name = "pktbuf") _scope (i : _ I.t) : _ O.t * Signal.t =
  let spec = Pe_util.spec i.clk i.rst_n in
  let spec_q = Pe_util.spec_clear i.clk (~:(i.rst_n) |: i.clear) in
  let men_q = reg spec ~enable:vdd vdd in
  let wr_ptr = wire 11 in
  let rd_ptr = wire 11 in
  let stored = wire 11 in
  let reading = wire 1 in
  let opened = wire 1 in
  let out_valid = wire 1 in
  let some = stored <>:. 0 in
  let idle = ~:reading &: ~:out_valid in
  let in_ready = i.enable &: men_q &: ~:(i.clear) &: (stored <>:. bytes) in
  let write = i.in_valid &: in_ready in
  let may_read = opened |: (i.start_level ==:. 0) in
  let read = i.enable &: men_q &: may_read &: ~:write &: ~:(i.clear) &: idle &: some in
  let enough = select stored 10 3 >=: i.start_level in
  wr_ptr <== reg spec_q ~enable:vdd (mux2 write (next_ptr wr_ptr) wr_ptr);
  rd_ptr <== reg spec_q ~enable:vdd (mux2 read (next_ptr rd_ptr) rd_ptr);
  stored
  <== reg spec_q ~enable:vdd (mux2 write (stored +:. 1) (mux2 read (stored -:. 1) stored));
  opened
  <== reg spec_q ~enable:vdd (mux2 (~:some &: idle) gnd (opened |: i.flush |: enough));
  reading <== reg spec_q ~enable:vdd read;
  let byte = memory name i spec_q ~write ~read ~wr_ptr ~rd_ptr in
  let out_data = reg_fb spec_q ~width:8 ~f:(fun old -> mux2 reading byte old) in
  out_valid
  <== reg spec_q ~enable:vdd (mux2 reading vdd (out_valid &: ~:(i.out_ready)));
  let level = stored +: uresize (reading |: out_valid) 11 in
  ( { O.in_ready; out_valid; out_data; level }
  , opened @: reading @: out_valid @: out_data @: stored )

let create scope i = fst (create_dbg scope i)

let hierarchical scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"pe_pktbuf" create i
