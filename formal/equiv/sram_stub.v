// Abstract 256x16 synchronous SRAM with the IHP macro port list.
// Formal equivalence uses this stub so gold and gate see defined memory
// behavior. It is not the foundry model and is not used by src/ synthesis.
`default_nettype none

module RM_IHPSG13_1P_256x16_c2_bm_bist (
    input  wire        A_CLK,
    input  wire        A_MEN,
    input  wire        A_WEN,
    input  wire        A_REN,
    input  wire [7:0]  A_ADDR,
    input  wire [15:0] A_DIN,
    input  wire        A_DLY,
    output reg  [15:0] A_DOUT,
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
  reg [15:0] mem [0:255];
  wire unused_tie = A_DLY ^ A_BIST_CLK ^ A_BIST_EN ^ A_BIST_MEN ^ A_BIST_WEN ^
                    A_BIST_REN ^ (|A_BIST_ADDR) ^ (|A_BIST_DIN) ^ (|A_BIST_BM);

  integer i;
  always @(posedge A_CLK) begin
    if (A_MEN && A_WEN) begin
      for (i = 0; i < 16; i = i + 1) begin
        if (A_BM[i]) mem[A_ADDR][i] <= A_DIN[i];
      end
    end
    if (A_MEN && A_REN) begin
      A_DOUT <= mem[A_ADDR];
    end
  end
endmodule
