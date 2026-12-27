`timescale 1ns / 1ps
// Programmable bit-serial CRC / LFSR. Width 1..32, optional reflect.
`default_nettype none

module pe_crc (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        init_pulse,
    input  wire        step_pulse,
    input  wire        step_bit,
    input  wire [31:0] poly,
    input  wire [31:0] init_val,
    input  wire [31:0] xorout,
    input  wire [5:0]  width,
    input  wire        refin,
    input  wire        refout,
    output wire [31:0] crc_raw,
    output wire [31:0] crc_out
);
  reg  [31:0] crc;
  wire [5:0]  w_sat;
  wire [4:0]  msb_idx;
  wire [31:0] mask;
  wire        msb;
  wire        lsb;
  wire        fb;
  wire [31:0] stepped;
  integer     i;

  assign w_sat  = (width == 6'd0) ? 6'd1 : ((width > 6'd32) ? 6'd32 : width);
  assign msb_idx = w_sat[4:0] - 5'd1;
  assign mask   = (w_sat == 6'd32) ? 32'hFFFF_FFFF : ((32'd1 << w_sat) - 32'd1);
  assign msb    = crc[msb_idx];
  assign lsb   = crc[0];
  assign fb    = refin ? (lsb ^ step_bit) : (msb ^ step_bit);

  assign stepped = refin ? ((crc >> 1) ^ (fb ? poly : 32'd0))
                         : ((crc << 1) ^ (fb ? poly : 32'd0));

  assign crc_raw = crc;

  // Optional bit-reflect of the width-limited CRC, then XOR-out.
  reg [31:0] crc_masked;
  always @(*) begin
    crc_masked = crc & mask;
  end

  reg [31:0] crc_ref;
  always @(*) begin
    crc_ref = 32'd0;
    for (i = 0; i < 32; i = i + 1) begin
      if (i < w_sat) begin
        crc_ref[i] = crc_masked[msb_idx - i[4:0]];
      end
    end
  end

  assign crc_out = (refout ? crc_ref : crc_masked) ^ (xorout & mask);

  always @(posedge clk) begin
    if (!rst_n) begin
      crc <= 32'd0;
    end else if (init_pulse) begin
      crc <= init_val & mask;
    end else if (step_pulse) begin
      crc <= stepped & mask;
    end
  end

`ifdef FORMAL
  reg f_past_valid;
  initial f_past_valid = 1'b0;
  always @(posedge clk) f_past_valid <= 1'b1;

  always @(posedge clk) begin
    assert (w_sat >= 6'd1);
    assert (w_sat <= 6'd32);
    if (f_past_valid && !$past(rst_n)) begin
      assert (crc == 32'd0);
    end
  end
`endif

endmodule
