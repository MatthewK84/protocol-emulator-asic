`timescale 1ns / 1ps
// 256 x 16 instruction memory, FF/regfile implementation for v1.
// Dual combinational read ports (one per lane), one host read port, one write port.
// SRAM replacement boundary: keep this port list if RM_IHPSG13_1P_256x16 is
// later substituted; see docs/architecture.md for the ExtendPowerStripes plan.
`default_nettype none

module pe_imem (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        we,
    input  wire [7:0]  waddr,
    input  wire [15:0] wdata,
    input  wire [7:0]  raddr0,
    input  wire [7:0]  raddr1,
    input  wire [7:0]  raddr_h,
    output wire [15:0] rdata0,
    output wire [15:0] rdata1,
    output wire [15:0] rdata_h
);
  reg [15:0] mem [0:255];

  assign rdata0  = mem[raddr0];
  assign rdata1  = mem[raddr1];
  assign rdata_h = mem[raddr_h];

  genvar gi;
  generate
    for (gi = 0; gi < 256; gi = gi + 1) begin : g_word
      always @(posedge clk) begin
        if (!rst_n) begin
          mem[gi] <= 16'h0000;
        end else if (we && (waddr == gi[7:0])) begin
          mem[gi] <= wdata;
        end
      end
    end
  endgenerate

`ifdef FORMAL
  always @(posedge clk) begin
    if (rst_n) begin
      assert (raddr0 <= 8'd255);
      assert (raddr1 <= 8'd255);
    end
  end
`endif
endmodule
