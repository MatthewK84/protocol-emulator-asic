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
  always @(posedge clk) begin
    if (rst_n) begin
      assert (stage1 == sync_out);
    end
    if (!rst_n) begin
      assert (stage0 == 1'b0);
      assert (stage1 == 1'b0);
    end
  end
`endif
endmodule
