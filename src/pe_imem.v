`timescale 1ns / 1ps
// 256 x 16 instruction memory: two IHP RM_IHPSG13_1P_256x16_c2_bm_bist macros.
// One macro per lane keeps dual-lane fetch free of port contention.
// Host writes are mirrored. Host reads come from lane 0 while the engines are halted.
// The macro registers its own inputs on the rising edge, so the next PC drives
// A_ADDR directly: PC and A_DOUT update together and fetch has a full cycle.
`default_nettype none

module pe_imem (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        host_sel,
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
  wire [7:0] addr0 = host_sel ? (we ? waddr : raddr_h) : raddr0;
  wire [7:0] addr1 = host_sel ? waddr : raddr1;

  // Registered enable keeps the macro idle until reset has been released.
  reg  men_q;
  wire write = host_sel && we && men_q;
  always @(posedge clk) begin
    if (!rst_n) begin
      men_q <= 1'b0;
    end else begin
      men_q <= 1'b1;
    end
  end

  // Instance names are referenced by MACROS in src/config.json.
  RM_IHPSG13_1P_256x16_c2_bm_bist sram0 (
      .A_CLK(clk),
      .A_MEN(men_q),
      .A_WEN(write),
      .A_REN(~write),
      .A_ADDR(addr0),
      .A_DIN(wdata),
      .A_DLY(1'b1),
      .A_DOUT(rdata0),
      .A_BM(16'hFFFF),
      .A_BIST_CLK(1'b0),
      .A_BIST_EN(1'b0),
      .A_BIST_MEN(1'b0),
      .A_BIST_WEN(1'b0),
      .A_BIST_REN(1'b0),
      .A_BIST_ADDR(8'd0),
      .A_BIST_DIN(16'd0),
      .A_BIST_BM(16'd0)
  );

  RM_IHPSG13_1P_256x16_c2_bm_bist sram1 (
      .A_CLK(clk),
      .A_MEN(men_q),
      .A_WEN(write),
      .A_REN(~write),
      .A_ADDR(addr1),
      .A_DIN(wdata),
      .A_DLY(1'b1),
      .A_DOUT(rdata1),
      .A_BM(16'hFFFF),
      .A_BIST_CLK(1'b0),
      .A_BIST_EN(1'b0),
      .A_BIST_MEN(1'b0),
      .A_BIST_WEN(1'b0),
      .A_BIST_REN(1'b0),
      .A_BIST_ADDR(8'd0),
      .A_BIST_DIN(16'd0),
      .A_BIST_BM(16'd0)
  );

  assign rdata_h = rdata0;

`ifdef FORMAL
  always @(posedge clk) begin
    if (!host_sel) begin
      assert (!write);
    end
    if (!men_q) begin
      assert (!write);
    end
  end
`endif
endmodule
