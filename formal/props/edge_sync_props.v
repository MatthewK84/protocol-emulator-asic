// Line-code helper: bit history moves only on a strobe, the stuffing flags match
// a plain record of the last seven decoded bits, and Manchester pairs halves.
`default_nettype none
module edge_sync_props (
    input wire clk, input wire rst_n, input wire sample_en, input wire pin_sample,
    input wire clear, input wire [2:0] osr_cfg, input wire bit_strobe,
    input wire bit_man, input wire bit_pin, input wire bit_clear
);
  wire rise, fall, any_edge, nrzi_bit, stuff_drop, stuff_err, man_bit, man_viol, maj_bit;
  wire [2:0] ones_run;
  pe_edge_sync dut (
      .clk(clk), .rst_n(rst_n), .sample_en(sample_en), .pin_sample(pin_sample),
      .clear(clear), .osr_cfg(osr_cfg), .bit_strobe(bit_strobe), .bit_man(bit_man),
      .bit_pin(bit_pin), .bit_clear(bit_clear), .rise(rise), .fall(fall),
      .any_edge(any_edge), .nrzi_bit(nrzi_bit), .stuff_drop(stuff_drop),
      .stuff_err(stuff_err), .man_bit(man_bit), .man_viol(man_viol),
      .maj_bit(maj_bit), .ones_run(ones_run));

  (* hierconn *) wire \dut.man_phase ;
  (* hierconn *) wire \dut.man_first ;
  (* hierconn *) wire \dut.nrzi_prev ;
  wire       home = !rst_n || bit_clear;
  wire       nrzi = bit_strobe && !bit_man;
  reg        level;      // last strobed line level
  reg [6:0]  hist;       // last seven decoded bits, newest in bit 0
  reg        half, first;

  always @(posedge clk) begin
    if (home) begin
      level <= 1'b0;
      hist  <= 7'd0;
      half  <= 1'b0;
      first <= 1'b0;
    end else begin
      if (nrzi) begin
        level <= bit_pin;
        hist  <= {hist[5:0], bit_pin == level};
      end
      if (bit_strobe && bit_man) begin
        half  <= !half;
        first <= bit_pin;
      end
    end
  end

  // The first clock is a reset clock.
  reg live;
  initial live = 1'b0;
  always @(*) if (!live) assume (!rst_n);
  always @(posedge clk) begin
    live <= 1'b1;
    if (live) begin
      assert (\dut.nrzi_prev == level);
      assert (nrzi_bit == (bit_pin == level));
      // Six ones make the next bit a stuffed bit; a one in its place is an error.
      assert (stuff_drop == (&hist[6:1]));
      assert (stuff_err == (&hist));
      assert ((ones_run >= 3'd1) == hist[0]);
      assert ((ones_run >= 3'd2) == (&hist[1:0]));
      assert ((ones_run >= 3'd3) == (&hist[2:0]));
      assert ((ones_run >= 3'd4) == (&hist[3:0]));
      assert ((ones_run >= 3'd5) == (&hist[4:0]));
      assert ((ones_run >= 3'd6) == (&hist[5:0]));
      assert ((ones_run >= 3'd7) == (&hist));
      assert (\dut.man_phase == half);
      assert (\dut.man_first == first);
      assert (man_bit == bit_pin);
      assert (man_viol == (half && (first == bit_pin)));
      assert (any_edge == (rise || fall));
      if (!sample_en) assert (!any_edge);
    end
  end
endmodule
