(* 256x16 instruction memory. One-cycle registered SRAM read. *)

open Hardcaml
open Signal

module I = struct
  type 'a t =
    { clk : 'a
    ; rst_n : 'a
    ; host_sel : 'a
    ; we : 'a
    ; waddr : 'a [@bits 8]
    ; wdata : 'a [@bits 16]
    ; raddr0 : 'a [@bits 8]
    ; raddr1 : 'a [@bits 8]
    ; raddr_h : 'a [@bits 8]
    }
  [@@deriving sexp_of, hardcaml]
end

module O = struct
  type 'a t =
    { rdata0 : 'a [@bits 16]
    ; rdata1 : 'a [@bits 16]
    ; rdata_h : 'a [@bits 16]
    }
  [@@deriving sexp_of, hardcaml]
end

let addr0 host_sel we waddr raddr_h raddr0 =
  mux2 host_sel (mux2 we waddr raddr_h) raddr0

let addr1 host_sel waddr raddr1 = mux2 host_sel waddr raddr1

let create _scope (i : _ I.t) : _ O.t =
  (* Match src/pe_imem.v: capture SRAM inputs on the falling edge. *)
  let spec = Reg_spec.create () ~clock:(~:(i.clk)) ~clear:(~:(i.rst_n)) in
  let a0 = addr0 i.host_sel i.we i.waddr i.raddr_h i.raddr0 in
  let a1 = addr1 i.host_sel i.waddr i.raddr1 in
  let write = i.host_sel &: i.we in
  let men_q = reg spec ~enable:vdd vdd -- "men_q" in
  let write_q = reg spec ~enable:vdd write -- "write_q" in
  let addr0_q = reg spec ~enable:vdd a0 -- "addr0_q" in
  let addr1_q = reg spec ~enable:vdd a1 -- "addr1_q" in
  let wdata_q = reg spec ~enable:vdd i.wdata -- "wdata_q" in
  let q =
    Ram.create ~collision_mode:Ram.Collision_mode.Read_before_write ~size:256
      ~write_ports:
        [| { Write_port.write_clock = i.clk
           ; write_address = addr0_q
           ; write_enable = write_q &: men_q
           ; write_data = wdata_q
           }
        |]
      ~read_ports:
        [| { Read_port.read_clock = i.clk; read_address = addr0_q; read_enable = men_q }
         ; { Read_port.read_clock = i.clk; read_address = addr1_q; read_enable = men_q }
        |]
      ()
  in
  { O.rdata0 = q.(0); rdata1 = q.(1); rdata_h = q.(0) }

let hierarchical scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"pe_imem" create i
