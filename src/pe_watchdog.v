`timescale 1ns / 1ps
// 16-bit down counter used to bound WAIT / FIFO / TRIG / SYNC stalls.
// A programmed value of 0 is treated as 65536 cycles.
// expired stays low until a load has armed the counter, so the first stall
// cycle cannot retire on the reset count of 0.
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
  reg        armed;
  wire [16:0] load_ext;

  assign load_ext = (load_val == 16'd0) ? 17'd65536 : {1'b0, load_val};
  assign remain   = count[15:0];
  assign expired  = armed && (count == 17'd0);

  always @(posedge clk) begin
    if (!rst_n) begin
      count <= 17'd0;
      armed <= 1'b0;
    end else if (load) begin
      count <= load_ext;
      armed <= 1'b1;
    end else if (tick && armed && (count != 17'd0)) begin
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
      assert (expired == (armed && (count == 17'd0)));
      if (!armed) begin
        assert (expired == 1'b0);
      end
    end
    if (f_past_valid && !$past(rst_n)) begin
      assert (count == 17'd0);
      assert (armed == 1'b0);
    end
  end
`endif
endmodule
