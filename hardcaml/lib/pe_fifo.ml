(* Depth-4, 8-bit FIFO. Push when full and pop when empty are ignored. *)

open Hardcaml
open Signal

module I = struct
  type 'a t =
    { clk : 'a
    ; rst_n : 'a
    ; push : 'a
    ; pop : 'a
    ; din : 'a [@bits 8]
    }
  [@@deriving sexp_of, hardcaml]
end

module O = struct
  type 'a t =
    { dout : 'a [@bits 8]
    ; empty : 'a
    ; full : 'a
    ; level : 'a [@bits 3]
    }
  [@@deriving sexp_of, hardcaml]
end

let mem_next do_push wr_ptr din idx prev =
  mux2 (do_push &: (wr_ptr ==:. idx)) din prev

let count_next do_push do_pop prev =
  mux2 (do_push &: ~:do_pop) (prev +:. 1)
    (mux2 (~:do_push &: do_pop) (prev -:. 1) prev)

let create _scope (i : _ I.t) : _ O.t =
  let spec = Pe_util.spec i.clk i.rst_n in
  let count = wire 3 -- "count" in
  let wr_ptr = wire 2 -- "wr_ptr" in
  let rd_ptr = wire 2 -- "rd_ptr" in
  let empty = count ==:. 0 in
  let full = count ==:. Pe_isa.fifo_depth in
  let do_push = i.push &: ~:full in
  let do_pop = i.pop &: ~:empty in
  let m idx name = reg_fb spec ~width:8 ~f:(mem_next do_push wr_ptr i.din idx) -- name in
  let mem0 = m 0 "mem0" in
  let mem1 = m 1 "mem1" in
  let mem2 = m 2 "mem2" in
  let mem3 = m 3 "mem3" in
  wr_ptr <== reg spec ~enable:vdd (mux2 do_push (wr_ptr +:. 1) wr_ptr);
  rd_ptr <== reg spec ~enable:vdd (mux2 do_pop (rd_ptr +:. 1) rd_ptr);
  count <== reg spec ~enable:vdd (count_next do_push do_pop count);
  { O.dout = mux rd_ptr [ mem0; mem1; mem2; mem3 ]
  ; empty
  ; full
  ; level = count
  }

let hierarchical scope i =
  let module H = Hierarchy.In_scope (I) (O) in
  H.hierarchical ~scope ~name:"pe_fifo" create i
