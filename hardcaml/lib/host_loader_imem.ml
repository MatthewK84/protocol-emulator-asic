(* Program memory requests of the host loader: both copies at once, or one lane's copy. *)

open Hardcaml
open Signal

type t =
  { we : Signal.t
  ; rsel : Signal.t
  ; addr : Signal.t
  ; wdata : Signal.t
  ; wait_cnt : Signal.t
  }

let request spec cs_fall at b1 b2 b3 byte_in =
  let ok = Host_loader_cmd.lane_ok b1 in
  let both = at 3 Pe_host.h_wr_imem in
  let one = at 4 Pe_host.h_wr_imem_lane in
  let read_both = at 1 Pe_host.h_rd_imem in
  let read_one = at 2 Pe_host.h_rd_imem_lane &: ok in
  let r = reg spec ~enable:vdd in
  let keep w f = reg_fb spec ~width:w ~f in
  { we = r (repeat both 2 |: (repeat (one &: ok) 2 &: (bit b1 0 @: ~:(bit b1 0))))
  ; rsel = keep 1 (fun old -> mux2 read_one (bit b1 0) (old &: ~:cs_fall))
  ; addr =
      keep 8 (fun old ->
          mux2 (read_both |: read_one) byte_in (mux2 both b1 (mux2 one b2 old)))
  ; wdata =
      keep 16 (fun old -> mux2 both (b2 @: byte_in) (mux2 one (b3 @: byte_in) old))
  ; wait_cnt =
      keep 2 (fun old ->
          mux2 (read_both |: read_one) (Pe_util.u 2 2)
            (mux2 (old <>:. 0) (old -:. 1) (zero 2)))
  }
