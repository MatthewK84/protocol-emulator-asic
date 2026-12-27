// CRC: the reflected and unreflected engines are mirror images of each other for
// every width, polynomial, initial value, and bit stream. A textbook long-division
// step checks the unreflected one independently.
`default_nettype none
module crc_props (
    input wire clk, input wire rst_n, input wire init_pulse, input wire step_pulse,
    input wire step_bit
);
  (* anyconst *) reg [31:0] poly;
  (* anyconst *) reg [31:0] init_val;
  (* anyconst *) reg [5:0]  width;
  wire [31:0] ones = 32'hFFFF_FFFF;
  wire [31:0] mask = ones >> (6'd32 - width);

  function [31:0] mirror;
    input [31:0] v;
    input [5:0]  w;
    integer k;
    begin
      mirror = 32'd0;
      for (k = 0; k < 32; k = k + 1) mirror[k] = v[31 - k];
      mirror = mirror >> (6'd32 - w);
    end
  endfunction

  wire [31:0] raw_n, out_n, raw_r, out_r;
  pe_crc dut (
      .clk(clk), .rst_n(rst_n), .init_pulse(init_pulse), .step_pulse(step_pulse),
      .step_bit(step_bit), .poly(poly), .init_val(init_val), .xorout(32'd0),
      .width(width), .refin(1'b0), .refout(1'b1), .crc_raw(raw_n), .crc_out(out_n));
  pe_crc dut_r (
      .clk(clk), .rst_n(rst_n), .init_pulse(init_pulse), .step_pulse(step_pulse),
      .step_bit(step_bit), .poly(mirror(poly, width)),
      .init_val(mirror(init_val, width)), .xorout(32'd0),
      .width(width), .refin(1'b1), .refout(1'b0), .crc_raw(raw_r), .crc_out(out_r));

  // Long division: bring the next bit in at the top of the remainder.
  reg  [31:0] rem;
  wire [32:0] wide = ({1'b0, rem} ^ ({32'd0, step_bit} << (width - 6'd1))) << 1;
  wire [31:0] next = (wide[width] ? (wide[31:0] ^ poly) : wide[31:0]) & mask;
  always @(posedge clk) begin
    if (!rst_n) rem <= 32'd0;
    else if (init_pulse) rem <= init_val & mask;
    else if (step_pulse) rem <= next;
  end

  always @(*) assume (width >= 6'd1 && width <= 6'd32);
  // The first clock is a reset clock.
  reg live;
  initial live = 1'b0;
  always @(*) if (!live) assume (!rst_n);
  always @(posedge clk) begin
    live <= 1'b1;
    if (live) begin
      assert ((raw_n & ~mask) == 32'd0);
      assert (raw_n == rem);
      assert (raw_r == mirror(raw_n, width));
      assert (out_n == out_r);
    end
  end
endmodule
