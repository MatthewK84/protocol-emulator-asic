(* Emit synthesizable Verilog for Hardcaml reference modules. *)

open Hardcaml

let mkdir_p dir =
  if Sys.file_exists dir then ()
  else Unix.mkdir dir 0o755

let write name circuit out_dir =
  let path = Filename.concat out_dir (name ^ ".v") in
  Rtl.output ~output_mode:(Rtl.Output_mode.To_file path) Verilog circuit

let emit_alu out_dir =
  let module C = Circuit.With_interface (Pe_alu.I) (Pe_alu.O) in
  write "pe_alu" (C.create_exn ~name:"pe_alu" (Pe_alu.create (Scope.create ()))) out_dir

let emit_decode out_dir =
  let module C = Circuit.With_interface (Pe_decode.I) (Pe_decode.O) in
  write "pe_decode"
    (C.create_exn ~name:"pe_decode" (Pe_decode.create (Scope.create ())))
    out_dir

let emit_crc out_dir =
  let module C = Circuit.With_interface (Pe_crc.I) (Pe_crc.O) in
  write "pe_crc" (C.create_exn ~name:"pe_crc" (Pe_crc.create (Scope.create ()))) out_dir

let emit_edge out_dir =
  let module C = Circuit.With_interface (Pe_edge_sync.I) (Pe_edge_sync.O) in
  write "pe_edge_sync"
    (C.create_exn ~name:"pe_edge_sync" (Pe_edge_sync.create (Scope.create ())))
    out_dir

let emit_trig out_dir =
  let module C = Circuit.With_interface (Pe_trig.I) (Pe_trig.O) in
  write "pe_trig" (C.create_exn ~name:"pe_trig" (Pe_trig.create (Scope.create ()))) out_dir

let emit_fifo out_dir =
  let module C = Circuit.With_interface (Pe_fifo.I) (Pe_fifo.O) in
  write "pe_fifo" (C.create_exn ~name:"pe_fifo" (Pe_fifo.create (Scope.create ()))) out_dir

let emit_pktbuf out_dir =
  let module C = Circuit.With_interface (Pe_pktbuf.I) (Pe_pktbuf.O) in
  write "pe_pktbuf"
    (C.create_exn ~name:"pe_pktbuf" (Pe_pktbuf.create (Scope.create ())))
    out_dir

let emit_regfile out_dir =
  let module C = Circuit.With_interface (Pe_regfile.I) (Pe_regfile.O) in
  write "pe_regfile"
    (C.create_exn ~name:"pe_regfile" (Pe_regfile.create (Scope.create ())))
    out_dir

let emit_imem out_dir =
  let module C = Circuit.With_interface (Pe_imem.I) (Pe_imem.O) in
  write "pe_imem" (C.create_exn ~name:"pe_imem" (Pe_imem.create (Scope.create ()))) out_dir

let emit_wd out_dir =
  let module C = Circuit.With_interface (Pe_watchdog.I) (Pe_watchdog.O) in
  write "pe_watchdog"
    (C.create_exn ~name:"pe_watchdog" (Pe_watchdog.create (Scope.create ())))
    out_dir

let emit_lat out_dir =
  let module C = Circuit.With_interface (Pe_latmon.I) (Pe_latmon.O) in
  write "pe_latmon"
    (C.create_exn ~name:"pe_latmon" (Pe_latmon.create (Scope.create ())))
    out_dir

let emit_lane out_dir =
  let scope = Scope.create ~flatten_design:false () in
  let module C = Circuit.With_interface (Pe_lane.I) (Pe_lane.O) in
  let circuit = C.create_exn ~name:"pe_lane" (Pe_lane.create ~reset_pc:0 scope) in
  Rtl.output ~database:(Scope.circuit_database scope)
    ~output_mode:(Rtl.Output_mode.In_directory out_dir) Verilog circuit

let emit_host out_dir =
  let scope = Scope.create ~flatten_design:false () in
  let module C = Circuit.With_interface (Host_loader.I) (Host_loader.O) in
  let circuit = C.create_exn ~name:"host_loader" (Host_loader.create scope) in
  Rtl.output ~database:(Scope.circuit_database scope)
    ~output_mode:(Rtl.Output_mode.In_directory out_dir) Verilog circuit

let emit_core out_dir =
  let scope = Scope.create ~flatten_design:false () in
  let module C = Circuit.With_interface (Pe_core.I) (Pe_core.O) in
  let circuit = C.create_exn ~name:"pe_core" (Pe_core.create scope) in
  Rtl.output ~database:(Scope.circuit_database scope)
    ~output_mode:(Rtl.Output_mode.In_directory out_dir) Verilog circuit

let emit_core_dbg out_dir =
  let scope = Scope.create ~flatten_design:false () in
  let module C = Circuit.With_interface (Pe_core.I) (Pe_core.Dbg) in
  let circuit = C.create_exn ~name:"pe_core_dbg" (Pe_core.create_dbg scope) in
  Rtl.output ~database:(Scope.circuit_database scope)
    ~output_mode:(Rtl.Output_mode.In_directory out_dir) Verilog circuit

let emit_top_dbg out_dir =
  let scope = Scope.create ~flatten_design:false () in
  let module C = Circuit.With_interface (Dual_pin_cpu_dbg.I) (Dual_pin_cpu_dbg.O) in
  let circuit =
    C.create_exn ~name:"tt_um_matthewk84_dual_pin_cpu_dbg"
      (Dual_pin_cpu_dbg.create scope)
  in
  Rtl.output ~database:(Scope.circuit_database scope)
    ~output_mode:(Rtl.Output_mode.In_directory out_dir) Verilog circuit

let replace_nb line =
  let b = Buffer.create (String.length line) in
  let i = ref 0 in
  let n = String.length line in
  while !i < n do
    if !i + 1 < n && line.[!i] = '<' && line.[!i + 1] = '=' then (
      Buffer.add_char b '=';
      i := !i + 2)
    else (
      Buffer.add_char b line.[!i];
      i := !i + 1)
  done;
  Buffer.contents b

let sanitize_file path =
  let ic = open_in path in
  let buf = really_input_string ic (in_channel_length ic) in
  close_in ic;
  let lines = Array.of_list (String.split_on_char '\n' buf) in
  let in_comb = ref false in
  for k = 0 to Array.length lines - 1 do
    let trimmed = String.trim lines.(k) in
    if String.length trimmed >= 8 && String.sub trimmed 0 7 = "always " then
      in_comb := String.contains trimmed '*';
    if !in_comb then lines.(k) <- replace_nb lines.(k);
    if trimmed = "end" then in_comb := false
  done;
  let body = String.concat "\n" (Array.to_list lines) in
  let used_vdd =
    let count = ref 0 in
    let i = ref 0 in
    while !i + 2 < String.length body do
      if String.sub body !i 3 = "vdd" then count := !count + 1;
      i := !i + 1
    done;
    !count > 2
  in
  let body =
    if used_vdd then body
    else
      body
      |> String.split_on_char '\n'
      |> List.filter (fun line ->
             let t = String.trim line in
             t <> "wire vdd;" && t <> "assign vdd = 1'b1;")
      |> String.concat "\n"
  in
  let oc = open_out path in
  output_string oc ("/* verilator lint_off UNUSEDSIGNAL */\n" ^ body);
  close_out oc

let sanitize_dir dir =
  Sys.readdir dir
  |> Array.iter (fun name ->
         if Filename.check_suffix name ".v" then sanitize_file (Filename.concat dir name))

let () =
  let out_dir = if Array.length Sys.argv > 1 then Sys.argv.(1) else "_build/verilog" in
  mkdir_p out_dir;
  emit_alu out_dir;
  emit_decode out_dir;
  emit_crc out_dir;
  emit_edge out_dir;
  emit_trig out_dir;
  emit_fifo out_dir;
  emit_pktbuf out_dir;
  emit_regfile out_dir;
  emit_imem out_dir;
  emit_wd out_dir;
  emit_lat out_dir;
  emit_lane out_dir;
  emit_host out_dir;
  emit_core out_dir;
  emit_core_dbg out_dir;
  emit_top_dbg out_dir;
  sanitize_dir out_dir
