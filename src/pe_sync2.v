`timescale 1ns / 1ps
// Two-flop synchronizer for asynchronous board inputs.
`default_nettype none

module pe_sync2 #(
    parameter RST_VAL = 1'b0
) (
    input  wire clk,
    input  wire rst_n,
    input  wire async_in,
    output wire sync_out
);
  reg stage0;
  reg stage1;

  always @(posedge clk) begin
    if (!rst_n) begin
      stage0 <= RST_VAL;
      stage1 <= RST_VAL;
    end else begin
      stage0 <= async_in;
      stage1 <= stage0;
    end
  end

  assign sync_out = stage1;

`ifdef FORMAL
  reg f_past_valid;
  initial f_past_valid = 1'b0;
  always @(posedge clk) f_past_valid <= 1'b1;

  always @(posedge clk) begin
    assert (stage1 == sync_out);
    if (f_past_valid && !$past(rst_n)) begin
      assert (stage0 == RST_VAL);
      assert (stage1 == RST_VAL);
    end
  end
`endif
endmodule
