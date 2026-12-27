`timescale 1ns / 1ps
// Four-line cross-lane trigger bus. SET holds a line high until CLR.
`default_nettype none

module pe_trig (
    input  wire       clk,
    input  wire       rst_n,
    input  wire [3:0] set0,
    input  wire [3:0] clr0,
    input  wire [3:0] set1,
    input  wire [3:0] clr1,
    input  wire       ext_trig,
    output wire [3:0] trig,
    output wire       any_trig
);
  reg [3:0] lines;

  assign trig     = lines;
  assign any_trig = |lines;

  always @(posedge clk) begin
    if (!rst_n) begin
      lines <= 4'd0;
    end else begin
      lines[0] <= (lines[0] | set0[0] | set1[0] | ext_trig) & ~(clr0[0] | clr1[0]);
      lines[1] <= (lines[1] | set0[1] | set1[1]) & ~(clr0[1] | clr1[1]);
      lines[2] <= (lines[2] | set0[2] | set1[2]) & ~(clr0[2] | clr1[2]);
      lines[3] <= (lines[3] | set0[3] | set1[3]) & ~(clr0[3] | clr1[3]);
    end
  end

`ifdef FORMAL
  reg f_past_valid;
  initial f_past_valid = 1'b0;
  always @(posedge clk) f_past_valid <= 1'b1;

  always @(posedge clk) begin
    assert (any_trig == (|lines));
    if (f_past_valid && !$past(rst_n)) begin
      assert (lines == 4'd0);
    end
  end
`endif
endmodule
