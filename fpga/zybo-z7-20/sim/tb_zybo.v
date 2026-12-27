// SPDX-License-Identifier: Apache-2.0
// Runs zybo_top with the loopback jumpers fitted. +cut=1 leaves out JE1-JE7 and
// +cut=2 leaves out JE2-JE3; the self-test must then fail. Any pin that two
// drivers fight over goes to X and stops the run.
`timescale 1ns / 1ps
`default_nettype none

module MMCME2_BASE #(
    parameter real CLKIN1_PERIOD = 0.0,
    parameter integer DIVCLK_DIVIDE = 1,
    parameter real CLKFBOUT_MULT_F = 5.0,
    parameter real CLKOUT0_DIVIDE_F = 1.0
) (
    input  wire CLKIN1, CLKFBIN, PWRDWN, RST,
    output wire CLKFBOUT, CLKFBOUTB, CLKOUT0, CLKOUT0B, CLKOUT1, CLKOUT1B, CLKOUT2,
    output wire CLKOUT2B, CLKOUT3, CLKOUT3B, CLKOUT4, CLKOUT5, CLKOUT6,
    output reg  LOCKED
);
  reg out = 1'b0;
  assign CLKOUT0 = out;
  assign CLKFBOUT = CLKIN1;
  always #(CLKIN1_PERIOD * DIVCLK_DIVIDE * CLKOUT0_DIVIDE_F / CLKFBOUT_MULT_F / 2.0) out = ~out;
  initial begin
    LOCKED = 1'b0;
    #200 LOCKED = 1'b1;
  end
endmodule

module BUFG (input wire I, output wire O);
  assign O = I;
endmodule

module tb_zybo;
  reg sysclk = 1'b0;
  wire phy_on;
  always #4 sysclk = ~sysclk && phy_on === 1'b1;
  wire [7:0] je;
  wire [3:0] led;
  wire r, g, b;
  integer cut = 0;
  reg fit1 = 1'b1, fit2 = 1'b1;
  pulldown pd [7:0] (je);
  tranif1 j1 (je[0], je[4], fit1);
  tranif1 j2 (je[1], je[2], fit2);

  zybo_top dut (
      .sysclk(sysclk), .btn(1'b0), .sw(2'b00), .led(led),
      .led6_r(r), .led6_g(g), .led6_b(b), .eth_rst_b(phy_on), .je(je),
      .jb_sck(1'b0), .jb_cs_n(1'b1), .jb_mosi(1'b0), .jb_miso(),
      .jb_run(1'b0), .jb_step(1'b0), .jb_ext_trig(1'b0), .jb_ready()
  );

  // Skip the board's 1 ms power-on hold.
  initial begin
    if ($value$plusargs("cut=%d", cut)) begin
      fit1 = cut != 1;
      fit2 = cut != 2;
    end
    #400 force dut.rst_count = 16'hFFFF;
    #100 release dut.rst_count;
  end

  always @(posedge dut.clk) begin
    if (!dut.rst && dut.st_rst_n && ^je === 1'bx) begin
      $display("CONTENTION test=%0d je=%b oe=%b", dut.st_test, je, dut.uio_oe);
      $finish;
    end
    if (g) begin
      $display("SELFTEST PASS tests=%0d time_us=%0d", dut.st_test, $time / 1000);
      $finish;
    end
    if (r) begin
      $display("SELFTEST FAIL test=%0d", dut.st_test);
      $finish;
    end
  end
  initial #20000000 begin
    $display("SELFTEST TIMEOUT");
    $finish;
  end
endmodule
`default_nettype wire
