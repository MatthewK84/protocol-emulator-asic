(* Two 256x16 instruction memories, one per lane. One-cycle registered SRAM read. *)

open Hardcaml
open Signal

module I = struct
  type 'a t =
    { clk : 'a
    ; rst_n : 'a
    ; host_sel : 'a
    ; we : 'a [@bits 2]
    ; rsel_h : 'a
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

(* One lane's copy. A write to either copy keeps both off the lane address. *)
let copy name (i : _ I.t) men_q we raddr =
  let host_addr = mux2 (i.we <>:. 0) i.waddr i.raddr_h in
  let address = mux2 i.host_sel host_addr raddr in
  let write = i.host_sel &: we &: men_q in
  (Ram.create ~name ~collision_mode:Ram.Collision_mode.Read_before_write ~size:256
     ~write_ports:
       [| { Write_port.write_clock = i.clk
          ; write_address = address
          ; write_enable = write
          ; write_data = i.wdata
          }
       |]
     ~read_ports:
       [| { Read_port.read_clock = i.clk
          ; read_address = address
          ; read_enable = men_q &: ~:write
          }
       |]
     ()).(0)

let create _scope (i : _ I.t) : _ O.t =
  (* Match src/pe_imem.v: the RAM registers its own inputs on the rising edge. *)
  let spec = Pe_util.spec i.clk i.rst_n in
  let men_q = reg spec ~enable:vdd vdd -- "men_q" in
  let rdata0 = copy "imem0" i men_q (bit i.we 0) i.raddr0 in
  let rdata1 = copy "imem1" i men_q (bit i.we 1) i.raddr1 in
  { O.rdata0; rdata1; rdata_h = mux2 i.rsel_h rdata1 rdata0 }

let hierarchical scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"pe_imem" create i
