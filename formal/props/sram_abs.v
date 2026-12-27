// SRAM abstraction for the top-level proof. One arbitrary address is tracked
// exactly; every other read returns an unconstrained word. Anything proved with
// this holds for the full 256-word memory.
`default_nettype none
module RM_IHPSG13_1P_256x16_c2_bm_bist (
    input  wire        A_CLK, input wire A_MEN, input wire A_WEN, input wire A_REN,
    input  wire [7:0]  A_ADDR, input wire [15:0] A_DIN, input wire A_DLY,
    output reg  [15:0] A_DOUT,
    input  wire [15:0] A_BM, input wire A_BIST_CLK, input wire A_BIST_EN,
    input  wire        A_BIST_MEN, input wire A_BIST_WEN, input wire A_BIST_REN,
    input  wire [7:0]  A_BIST_ADDR, input wire [15:0] A_BIST_DIN,
    input  wire [15:0] A_BIST_BM
);
  (* anyconst *) reg [7:0]  track;
  (* anyseq *)   reg [15:0] other;
  reg [15:0] word;
  reg [7:0]  last;
  always @(posedge A_CLK) begin
    if (A_MEN && A_WEN && (A_ADDR == track)) word <= (word & ~A_BM) | (A_DIN & A_BM);
    if (A_MEN && A_REN) begin
      last   <= A_ADDR;
      A_DOUT <= (A_ADDR == track) ? word : other;
    end
  end
endmodule
