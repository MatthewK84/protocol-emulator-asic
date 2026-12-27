`timescale 1ns / 1ps
// Eight 8-bit registers for one pin engine. Synchronous write, async read.
`default_nettype none

module pe_regfile (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       we,
    input  wire [2:0] waddr,
    input  wire [7:0] wdata,
    input  wire [2:0] raddr,
    output wire [7:0] rdata,
    input  wire [2:0] raddr2,
    output wire [7:0] rdata2,
    output wire [7:0] acc,
    output wire [7:0] xreg,
    output wire [7:0] yreg,
    output wire [7:0] osr,
    output wire [7:0] isr,
    output wire [7:0] cnt,
    output wire [7:0] wdl,
    output wire [7:0] wdh
);
  reg [7:0] r0, r1, r2, r3, r4, r5, r6, r7;

  assign acc  = r0;
  assign xreg = r1;
  assign yreg = r2;
  assign osr  = r3;
  assign isr  = r4;
  assign cnt  = r5;
  assign wdl  = r6;
  assign wdh  = r7;

  assign rdata = (raddr == 3'd0) ? r0 :
                 (raddr == 3'd1) ? r1 :
                 (raddr == 3'd2) ? r2 :
                 (raddr == 3'd3) ? r3 :
                 (raddr == 3'd4) ? r4 :
                 (raddr == 3'd5) ? r5 :
                 (raddr == 3'd6) ? r6 : r7;

  assign rdata2 = (raddr2 == 3'd0) ? r0 :
                  (raddr2 == 3'd1) ? r1 :
                  (raddr2 == 3'd2) ? r2 :
                  (raddr2 == 3'd3) ? r3 :
                  (raddr2 == 3'd4) ? r4 :
                  (raddr2 == 3'd5) ? r5 :
                  (raddr2 == 3'd6) ? r6 : r7;

  always @(posedge clk) begin
    if (!rst_n) begin
      r0 <= 8'd0;
      r1 <= 8'd0;
      r2 <= 8'd0;
      r3 <= 8'd0;
      r4 <= 8'd0;
      r5 <= 8'd0;
      r6 <= 8'd0;
      r7 <= 8'd0;
    end else if (we) begin
      case (waddr)
        3'd0: r0 <= wdata;
        3'd1: r1 <= wdata;
        3'd2: r2 <= wdata;
        3'd3: r3 <= wdata;
        3'd4: r4 <= wdata;
        3'd5: r5 <= wdata;
        3'd6: r6 <= wdata;
        default: r7 <= wdata;
      endcase
    end
  end

`ifdef FORMAL
  reg f_past_valid;
  initial f_past_valid = 1'b0;
  always @(posedge clk) f_past_valid <= 1'b1;

  always @(posedge clk) begin
    if (f_past_valid && !$past(rst_n)) begin
      assert (r0 == 8'd0);
      assert (r7 == 8'd0);
    end
    assert (acc == r0);
  end
`endif
endmodule
