// SPDX-License-Identifier: Apache-2.0
// Runs zybo_top with the loopback jumpers fitted. +cut=1 leaves out JE1-JE7 and
// +cut=2 leaves out JE2-JE3; +cut=4 removes the codec. The self-test must then fail. Any pin that two
// drivers fight over goes to X and stops the run.
`timescale 1ns / 1ps
`default_nettype none

module MMCME2_BASE #(
    parameter real CLKIN1_PERIOD = 0.0,
    parameter integer DIVCLK_DIVIDE = 1,
    parameter real CLKFBOUT_MULT_F = 5.0,
    parameter real CLKOUT0_DIVIDE_F = 1.0,
    parameter integer CLKOUT1_DIVIDE = 1
) (
    input  wire CLKIN1, CLKFBIN, PWRDWN, RST,
    output wire CLKFBOUT, CLKFBOUTB, CLKOUT0, CLKOUT0B, CLKOUT1, CLKOUT1B, CLKOUT2,
    output wire CLKOUT2B, CLKOUT3, CLKOUT3B, CLKOUT4, CLKOUT5, CLKOUT6,
    output reg  LOCKED
);
  reg out = 1'b0;
  assign CLKOUT0 = out;
  assign CLKOUT1 = 1'b0;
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

// SSM2603 control port, from its data sheet: 7-bit register, 9-bit value, read back low
// byte first. Register 0 starts at 0x097 and register 15 resets all.
module ssm2603_i2c (input wire present, inout wire scl, inout wire sda);
  reg [8:0] volume = 9'h1AA;  // unknown until a reset
  reg [7:0] shift = 8'd0;
  reg [6:0] register = 7'd0;
  reg       top = 1'b0, reading = 1'b0, active = 1'b0, pull = 1'b0;
  integer   count = 0, place = 0;
  wire [8:0] value = register == 7'd0 ? volume : 9'd0;
  wire [7:0] reply = place == 1 ? value[7:0] : {7'd0, value[8]};
  assign sda = (present && pull) ? 1'b0 : 1'bz;

  always @(negedge sda) if (scl === 1'b1) begin
    active <= 1'b1;
    count <= 0;
    place <= 0;
    reading <= 1'b0;
  end
  always @(posedge sda) if (scl === 1'b1) active <= 1'b0;
  always @(posedge scl) if (active) begin
    if (count < 8) shift <= {shift[6:0], sda === 1'b1};
    else if (reading && place > 0 && sda === 1'b1) active <= 1'b0;
    count <= count + 1;
  end
  always @(negedge scl) begin
    #300 pull <= 1'b0;
    if (active && count == 8 && !(reading && place > 0)) begin
      if (place > 0 || shift[7:1] == 7'h1A) pull <= 1'b1;
      else active <= 1'b0;
      if (place == 0) reading <= shift[0];
      if (place == 1) {register, top} <= shift;
      if (place == 2 && register == 7'd15) volume <= 9'h097;
      if (place == 2 && register == 7'd0) volume <= {top, shift};
    end
    if (active && count == 9) begin
      count <= 0;
      place <= place + 1;
      if (reading) pull <= place == 0 ? !value[7] : 1'b1;
    end
    if (active && reading && place > 0 && count > 0 && count < 8) pull <= !reply[7-count];
  end
endmodule

module tb_zybo;
  reg sysclk = 1'b0;
  wire phy_on;
  always #4 sysclk = ~sysclk && phy_on === 1'b1;
  wire [7:0] je;
  wire [3:0] led;
  wire r, g, b;
  integer cut = 0;
  integer laps = 0;  // above 0: SW1 is up, and the run ends after this many passes
  reg fit1 = 1'b1, fit2 = 1'b1;
  pulldown pd [7:0] (je);
  tranif1 j1 (je[0], je[4], fit1);
  tranif1 j2 (je[1], je[2], fit2);
  wire scl, sda;
  reg fit3 = 1'b1;
  pullup (scl);
  pullup (sda);
  ssm2603_i2c codec (.present(fit3), .scl(scl), .sda(sda));

  zybo_top dut (
      .sysclk(sysclk), .btn(1'b0), .sw({laps > 0, 1'b0}), .led(led),
      .led6_r(r), .led6_g(g), .led6_b(b), .eth_rst_b(phy_on), .je(je),
      .jb_sck(1'b0), .jb_cs_n(1'b1), .jb_mosi(1'b0), .jb_miso(),
      .jb_run(1'b0), .jb_step(1'b0), .jb_ext_trig(1'b0), .jb_ready(),
      .ac_mclk(), .ac_muten(), .ac_scl(scl), .ac_sda(sda)
  );

  // Skip the board's 1 ms power-on hold.
  initial begin
    if (!$value$plusargs("laps=%d", laps)) laps = 0;
    if ($value$plusargs("cut=%d", cut)) begin
      fit1 = cut != 1;
      fit2 = cut != 2;
      fit3 = cut != 4;
    end
    #400 force dut.rst_count = 16'hFFFF;
    #100 release dut.rst_count;
  end

  always @(posedge dut.clk) begin
    if (!dut.rst && dut.st_rst_n && ^je === 1'bx) begin
      $display("CONTENTION test=%0d je=%b oe=%b", dut.st_test, je, dut.uio_oe);
      $finish;
    end
    if (g && dut.st_passes >= laps) begin
      $display("SELFTEST PASS tests=%0d passes=%0d time_us=%0d", dut.st_test, dut.st_passes, $time / 1000);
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
