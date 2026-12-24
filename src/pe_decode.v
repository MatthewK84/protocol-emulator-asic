`timescale 1ns / 1ps
// Static field decode of one 16-bit instruction word.
`default_nettype none

module pe_decode (
    input  wire [15:0] instr,
    output wire [4:0]  opcode,
    output wire [2:0]  f_rrr,
    output wire [2:0]  f_sss,
    output wire [1:0]  f_pin,
    output wire        f_bit,
    output wire [7:0]  f_imm8,
    output wire [4:0]  f_imm5,
    output wire [1:0]  f_mode2,
    output wire        illegal
);
  assign opcode  = instr[15:11];
  assign f_rrr   = instr[10:8];
  assign f_sss   = instr[7:5];
  assign f_pin   = instr[10:9];
  assign f_bit   = instr[8];
  assign f_imm8  = instr[7:0];
  assign f_imm5  = instr[4:0];
  assign f_mode2 = instr[10:9];
  assign illegal = (opcode > 5'h13);

`ifdef FORMAL
  always @(*) begin
    assert (opcode == instr[15:11]);
    if (opcode <= 5'h13) begin
      assert (illegal == 1'b0);
    end
  end
`endif
endmodule
