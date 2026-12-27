// Small leaves: ALU, decoder, register file, trigger bus, synchronizer.
`default_nettype none
module leaf_props (
    input wire clk, input wire rst_n, input wire [15:0] instr, input wire [7:0] a,
    input wire [7:0] y, input wire we, input wire [2:0] waddr, input wire [7:0] wdata,
    input wire [2:0] raddr, input wire [2:0] raddr2, input wire [3:0] set0,
    input wire [3:0] clr0, input wire [3:0] set1, input wire [3:0] clr1,
    input wire ext_trig, input wire async_in
);
  wire [4:0] opcode, f_imm5;
  wire [2:0] f_rrr, f_sss;
  wire [1:0] f_pin, f_mode2;
  wire [7:0] f_imm8, result;
  wire       f_bit, illegal;
  pe_decode u_dec (.instr(instr), .opcode(opcode), .f_rrr(f_rrr), .f_sss(f_sss),
                   .f_pin(f_pin), .f_bit(f_bit), .f_imm8(f_imm8), .f_imm5(f_imm5),
                   .f_mode2(f_mode2), .illegal(illegal));
  wire [2:0] shift = (f_imm5[2:0] == 3'd0) ? 3'd1 : f_imm5[2:0];
  pe_alu u_alu (.op(f_rrr), .a(a), .y(y), .imm5(f_imm5), .result(result));

  wire [7:0] rdata, rdata2, acc, xreg, yreg, osr, isr, cnt, wdl, wdh;
  pe_regfile u_rf (.clk(clk), .rst_n(rst_n), .we(we), .waddr(waddr), .wdata(wdata),
                   .raddr(raddr), .rdata(rdata), .raddr2(raddr2), .rdata2(rdata2),
                   .acc(acc), .xreg(xreg), .yreg(yreg), .osr(osr), .isr(isr),
                   .cnt(cnt), .wdl(wdl), .wdh(wdh));
  wire [63:0] regs = {wdh, wdl, cnt, isr, osr, yreg, xreg, acc};

  wire [3:0] trig;
  wire       any_trig, sync_out;
  pe_trig u_trig (.clk(clk), .rst_n(rst_n), .set0(set0), .clr0(clr0), .set1(set1),
                  .clr1(clr1), .ext_trig(ext_trig), .trig(trig), .any_trig(any_trig));
  pe_sync2 u_sync (.clk(clk), .rst_n(rst_n), .async_in(async_in), .sync_out(sync_out));

  // Any one register behaves as a memory cell, untouched by other writes.
  (* anyconst *) reg [2:0] which;
  reg [7:0] cell_q;
  always @(posedge clk) begin
    if (!rst_n) cell_q <= 8'd0;
    else if (we && (waddr == which)) cell_q <= wdata;
  end

  // The first clock is a reset clock.
  reg [1:0] age;
  initial age = 2'd0;
  always @(*) if (age == 2'd0) assume (!rst_n);
  always @(posedge clk) begin
    if (age != 2'd2) age <= age + 2'd1;
    assert (illegal == (instr[15:11] > 5'h13));
    // Shift distance is 1..7; a zero field means 1.
    if (f_rrr == 3'd0) assert (result == a << shift);
    if (f_rrr == 3'd1) assert (result == a >> shift);
    if (f_rrr == 3'd5) assert (result == a + {3'd0, f_imm5});
    if (f_rrr == 3'd6) assert (result == a - {3'd0, f_imm5});
    if (age != 2'd0) begin
      assert (regs[8*which +: 8] == cell_q);
      if (raddr == which) assert (rdata == cell_q);
      if (raddr2 == which) assert (rdata2 == cell_q);
      if ($past(rst_n)) begin
        // Clear wins over set, and a line holds until cleared.
        assert ((trig & $past(clr0 | clr1)) == 4'd0);
        assert (trig == ($past(trig | set0 | set1 | {3'd0, ext_trig}) & ~$past(clr0 | clr1)));
      end
    end
    if ((age == 2'd2) && $past(rst_n) && $past(rst_n, 2))
      assert (sync_out == $past(async_in, 2));
  end
endmodule
