// SPDX-License-Identifier: Apache-2.0
// Writes uio_out and uio_oe once per clock, the way the ILA on the board samples them.
`timescale 1ns / 1ps
`default_nettype none

module dump_pins;
  integer file;
  initial file = $fopen("pins.txt", "w");
  always @(posedge tb_zybo.dut.clk) $fdisplay(file, "%h%h", tb_zybo.dut.uio_out, tb_zybo.dut.uio_oe);
endmodule
`default_nettype wire
