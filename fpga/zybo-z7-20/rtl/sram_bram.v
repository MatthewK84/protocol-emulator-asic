// SPDX-License-Identifier: Apache-2.0
// Block RAM stand-in for the IHP SRAM macro. Same name and ports, so src/ is
// unchanged. Compile it instead of src/sram_bb.v. A read takes one clock and the
// output holds when the macro is idle or writing. The bit mask works in whole bytes,
// which is all src/ uses. BIST is not modeled: src/ ties it off.
`timescale 1ns / 1ps
`default_nettype none

/* verilator lint_off UNUSEDSIGNAL */
module RM_IHPSG13_1P_256x16_c2_bm_bist (
    input  wire        A_CLK,
    input  wire        A_MEN,
    input  wire        A_WEN,
    input  wire        A_REN,
    input  wire [7:0]  A_ADDR,
    input  wire [15:0] A_DIN,
    input  wire        A_DLY,
    output wire [15:0] A_DOUT,
    input  wire [15:0] A_BM,
    input  wire        A_BIST_CLK,
    input  wire        A_BIST_EN,
    input  wire        A_BIST_MEN,
    input  wire        A_BIST_WEN,
    input  wire        A_BIST_REN,
    input  wire [7:0]  A_BIST_ADDR,
    input  wire [15:0] A_BIST_DIN,
    input  wire [15:0] A_BIST_BM
);
  (* ram_style = "block" *) reg [15:0] mem [0:255];
  reg [15:0] dout;

  always @(posedge A_CLK) begin
    if (A_MEN) begin
      if (A_WEN) begin
        if (A_BM[0]) mem[A_ADDR][7:0]  <= A_DIN[7:0];
        if (A_BM[8]) mem[A_ADDR][15:8] <= A_DIN[15:8];
      end else if (A_REN) begin
        dout <= mem[A_ADDR];
      end
    end
  end

  assign A_DOUT = dout;
endmodule
/* verilator lint_on UNUSEDSIGNAL */
`default_nettype wire
