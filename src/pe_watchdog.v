`timescale 1ns / 1ps
// 16-bit down counter used to bound WAIT / FIFO / TRIG / SYNC stalls.
// A programmed value of 0 is treated as 65536 cycles.
`default_nettype none

module pe_watchdog (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        load,
    input  wire        tick,
    input  wire [15:0] load_val,
    output wire        expired,
    output wire [15:0] remain
);
  reg [16:0] count;
  wire [16:0] load_ext;

  assign load_ext = (load_val == 16'd0) ? 17'd65536 : {1'b0, load_val};
  assign remain   = count[15:0];
  assign expired  = (count == 17'd0);

  always @(posedge clk) begin
    if (!rst_n) begin
      count <= 17'd0;
    end else if (load) begin
      count <= load_ext;
    end else if (tick && (count != 17'd0)) begin
      count <= count - 17'd1;
    end
  end

`ifdef FORMAL
  reg f_past_valid;
  initial f_past_valid = 1'b0;
  initial assume (!rst_n);
  always @(posedge clk) begin
    f_past_valid <= 1'b1;
    if (rst_n) begin
      assert (count <= 17'd65536);
    end
    if (f_past_valid && !$past(rst_n)) begin
      assert (count == 17'd0);
    end
  end
`endif
endmodule
