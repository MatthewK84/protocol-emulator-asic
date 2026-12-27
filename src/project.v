`timescale 1ns / 1ps
/*
 * Dual-Engine Pin CPU v2
 * Copyright (c) 2026 Matthew Kolakowski
 * SPDX-License-Identifier: Apache-2.0
 */

`default_nettype none

module tt_um_matthewk84_dual_pin_cpu (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);
  wire rst_n_i = rst_n && ena;

  wire ui_s0, ui_s1, ui_s2, ui_s3, ui_s4, ui_s5, ui_s6, ui_s7;
  wire io_s0, io_s1, io_s2, io_s3, io_s4, io_s5, io_s6, io_s7;

  pe_sync2 s_ui0 (.clk(clk), .rst_n(rst_n_i), .async_in(ui_in[0]), .sync_out(ui_s0));
  pe_sync2 #(.RST_VAL(1'b1)) s_ui1 (.clk(clk), .rst_n(rst_n_i), .async_in(ui_in[1]), .sync_out(ui_s1));
  pe_sync2 s_ui2 (.clk(clk), .rst_n(rst_n_i), .async_in(ui_in[2]), .sync_out(ui_s2));
  pe_sync2 s_ui3 (.clk(clk), .rst_n(rst_n_i), .async_in(ui_in[3]), .sync_out(ui_s3));
  pe_sync2 s_ui4 (.clk(clk), .rst_n(rst_n_i), .async_in(ui_in[4]), .sync_out(ui_s4));
  pe_sync2 s_ui5 (.clk(clk), .rst_n(rst_n_i), .async_in(ui_in[5]), .sync_out(ui_s5));
  pe_sync2 s_ui6 (.clk(clk), .rst_n(rst_n_i), .async_in(ui_in[6]), .sync_out(ui_s6));
  pe_sync2 s_ui7 (.clk(clk), .rst_n(rst_n_i), .async_in(ui_in[7]), .sync_out(ui_s7));

  pe_sync2 s_io0 (.clk(clk), .rst_n(rst_n_i), .async_in(uio_in[0]), .sync_out(io_s0));
  pe_sync2 s_io1 (.clk(clk), .rst_n(rst_n_i), .async_in(uio_in[1]), .sync_out(io_s1));
  pe_sync2 s_io2 (.clk(clk), .rst_n(rst_n_i), .async_in(uio_in[2]), .sync_out(io_s2));
  pe_sync2 s_io3 (.clk(clk), .rst_n(rst_n_i), .async_in(uio_in[3]), .sync_out(io_s3));
  pe_sync2 s_io4 (.clk(clk), .rst_n(rst_n_i), .async_in(uio_in[4]), .sync_out(io_s4));
  pe_sync2 s_io5 (.clk(clk), .rst_n(rst_n_i), .async_in(uio_in[5]), .sync_out(io_s5));
  pe_sync2 s_io6 (.clk(clk), .rst_n(rst_n_i), .async_in(uio_in[6]), .sync_out(io_s6));
  pe_sync2 s_io7 (.clk(clk), .rst_n(rst_n_i), .async_in(uio_in[7]), .sync_out(io_s7));

  wire [7:0] ui_sync  = {ui_s7, ui_s6, ui_s5, ui_s4, ui_s3, ui_s2, ui_s1, ui_s0};
  wire [7:0] uio_sync = {io_s7, io_s6, io_s5, io_s4, io_s3, io_s2, io_s1, io_s0};

  pe_core u_core (
      .clk(clk),
      .rst_n(rst_n),
      .ena(ena),
      .ui_sync(ui_sync),
      .uio_sync(uio_sync),
      .uo_out(uo_out),
      .uio_out(uio_out),
      .uio_oe(uio_oe)
  );

`ifdef FORMAL
  reg f_past_valid;
  initial f_past_valid = 1'b0;
  always @(posedge clk) f_past_valid <= 1'b1;

  always @(posedge clk) begin
    if (!ena) begin
      assert (uio_oe == 8'd0);
    end
    if (f_past_valid && !$past(rst_n)) begin
      assert (uio_oe == 8'd0);
      assert (uio_out == 8'd0);
    end
  end
`endif
endmodule
