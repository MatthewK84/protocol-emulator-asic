(* Host SPI command coverage. Mode 0, 8 core clocks per bit edge pair. *)

open Hardcaml
open Signal

let idle i =
let i : _ Host_loader.I.t = i in
  i.sck := Bits.gnd;
  i.cs_n := Bits.vdd;
  i.mosi := Bits.gnd

let cycle sim = Cyclesim.cycle sim

let xfer_bit sim bit =
let i : _ Host_loader.I.t = Cyclesim.inputs sim in
let o : _ Host_loader.O.t = Cyclesim.outputs sim in
  i.mosi := if bit then Bits.vdd else Bits.gnd;
  cycle sim;
  cycle sim;
  i.sck := Bits.vdd;
  cycle sim;
  cycle sim;
let miso = Bits.to_int !(o.miso) in
  i.sck := Bits.gnd;
  cycle sim;
  cycle sim;
  miso

let xfer_hi sim byte acc =
  for i = 7 downto 4 do
    acc := (!acc lsl 1) lor xfer_bit sim (((byte lsr i) land 1) <> 0)
  done

let xfer_lo sim byte acc =
  for i = 3 downto 0 do
    acc := (!acc lsl 1) lor xfer_bit sim (((byte lsr i) land 1) <> 0)
  done

let xfer_byte sim byte =
let acc = ref 0 in
  xfer_hi sim byte acc;
  xfer_lo sim byte acc;
  !acc

let host_setup sim =
let i : _ Host_loader.I.t = Cyclesim.inputs sim in
  i.rst_n := Bits.gnd;
  i.imem_rdata := Bits.of_int ~width:16 0xA55A;
  i.tx_full0 := Bits.gnd;
  i.tx_full1 := Bits.gnd;
  i.rx_data0 := Bits.of_int ~width:8 0x11;
  i.rx_data1 := Bits.of_int ~width:8 0x22;
  i.rx_empty0 := Bits.gnd;
  i.rx_empty1 := Bits.gnd;
  i.status_byte := Bits.of_int ~width:8 0x81;
  i.fault_byte := Bits.of_int ~width:8 0x02;
  i.ts0 := Bits.of_int ~width:16 0x1234;
  i.ts1 := Bits.of_int ~width:16 0xABCD;
  i.tx_level := Bits.of_int ~width:11 0x534;
  i.rx_level := Bits.of_int ~width:12 0x856;
  idle i;
  cycle sim;
  i.rst_n := Bits.vdd;
  cycle sim

let host_one sim cmd =
let i : _ Host_loader.I.t = Cyclesim.inputs sim in
  i.cs_n := Bits.gnd;
  cycle sim;
  ignore (xfer_byte sim cmd);
let r = xfer_byte sim 0x00 in
  Printf.printf "cmd=%02x resp=%02x\n" cmd r;
  i.cs_n := Bits.vdd;
  cycle sim;
  cycle sim

let%expect_test "host commands including ID" =
let module Sim = Cyclesim.With_interface (Host_loader.I) (Host_loader.O) in
let sim = Sim.create (Host_loader.create (Scope.create ())) in
  host_setup sim;
  List.iter (host_one sim)
    [ Pe_host.h_nop; Pe_host.h_id; Pe_host.h_wr_imem; Pe_host.h_rd_imem
    ; Pe_host.h_wr_cfg; Pe_host.h_rd_stat; Pe_host.h_tx_push; Pe_host.h_rx_pop
    ; Pe_host.h_start; Pe_host.h_halt; Pe_host.h_eng_rst; Pe_host.h_rd_ts
    ; Pe_host.h_wr_crc; Pe_host.h_wr_edge; Pe_host.h_rd_fault; Pe_host.h_tx_burst
    ; Pe_host.h_rx_burst; Pe_host.h_buf_cfg; Pe_host.h_rd_level; Pe_host.h_wr_imem_lane
    ; Pe_host.h_rd_imem_lane; 0x7F ];
  [%expect
    {|
    cmd=00 resp=00
    cmd=01 resp=d2
    cmd=02 resp=00
    cmd=03 resp=00
    cmd=04 resp=00
    cmd=05 resp=81
    cmd=06 resp=00
    cmd=07 resp=00
    cmd=08 resp=00
    cmd=09 resp=00
    cmd=0a resp=00
    cmd=0b resp=00
    cmd=0c resp=00
    cmd=0d resp=00
    cmd=0e resp=02
    cmd=0f resp=00
    cmd=10 resp=00
    cmd=11 resp=00
    cmd=12 resp=00
    cmd=13 resp=00
    cmd=14 resp=00
    cmd=7f resp=00
    |}]
