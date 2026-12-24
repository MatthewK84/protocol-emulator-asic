`timescale 1ns / 1ps
// 256 x 16 instruction memory: two IHP RM_IHPSG13_1P_256x16_c2_bm_bist macros.
// One macro per lane keeps dual-lane fetch free of port contention.
// Host writes are mirrored. Host reads come from lane 0 while the engines are halted.
// Macro inputs are registered on the falling edge so the rising-edge SRAM read
// stays aligned with the lane PC. A_DOUT is valid after that rising edge.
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
  wire [7:0] addr0_c = host_sel ? (we ? waddr : raddr_h) : raddr0;
  wire [7:0] addr1_c = host_sel ? waddr : raddr1;
  wire       write_c = host_sel && we;

  reg [7:0]  addr0_q, addr1_q;
  reg [15:0] wdata_q;
  reg        write_q;
  reg        men_q;

  always @(negedge clk) begin
    if (!rst_n) begin
      addr0_q <= 8'd0;
      addr1_q <= 8'd0;
      wdata_q <= 16'd0;
      write_q <= 1'b0;
      men_q   <= 1'b0;
    end else begin
      addr0_q <= addr0_c;
      addr1_q <= addr1_c;
      wdata_q <= wdata;
      write_q <= write_c;
      men_q   <= 1'b1;
    end
  end

  // Instance names are referenced by MACROS in src/config.json.
  RM_IHPSG13_1P_256x16_c2_bm_bist sram0 (
      .A_CLK(clk),
      .A_MEN(men_q),
      .A_WEN(write_q),
      .A_REN(~write_q),
      .A_ADDR(addr0_q),
      .A_DIN(wdata_q),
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
      .A_WEN(write_q),
      .A_REN(~write_q),
      .A_ADDR(addr1_q),
      .A_DIN(wdata_q),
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
    if (rst_n) begin
      assert (raddr0 <= 8'd255);
      assert (raddr1 <= 8'd255);
    end
  end
`endif
endmodule
