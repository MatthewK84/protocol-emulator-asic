`timescale 1ns / 1ps
// Combinational 8-bit ALU. Shift amount 0 is treated as 1.
`default_nettype none

module pe_alu (
    input  wire [2:0] op,
    input  wire [7:0] a,
    input  wire [7:0] y,
    input  wire [4:0] imm5,
    output reg  [7:0] result
);
  wire [2:0] shamt;
  assign shamt = (imm5[2:0] == 3'd0) ? 3'd1 : imm5[2:0];

  always @(*) begin
    case (op)
      3'd0: result = a << shamt;
      3'd1: result = a >> shamt;
      3'd2: result = a & y;
      3'd3: result = a | y;
      3'd4: result = a ^ y;
      3'd5: result = a + {3'd0, imm5};
      3'd6: result = a - {3'd0, imm5};
      default: result = ~a;
    endcase
  end

`ifdef FORMAL
  always @(*) begin
    assert (op <= 3'd7);
    if (op == 3'd7) begin
      assert (result == ~a);
    end
  end
`endif
endmodule
