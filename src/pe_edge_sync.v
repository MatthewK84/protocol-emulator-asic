`timescale 1ns / 1ps
// Stretch-protocol helper. Not a protocol FSM.
// Per-clock part (sample_en): edge history and majority oversample.
// Per-bit part (bit_strobe): NRZI decode, USB stuff tracking, and Manchester
// half-bit pairing. These advance once per executed SYNC instruction, so the
// program sets the bit time and any clock-to-bit ratio works.
`default_nettype none

module pe_edge_sync (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       sample_en,
    input  wire       pin_sample,
    input  wire       clear,
    input  wire [2:0] osr_cfg,
    input  wire       bit_strobe,
    input  wire       bit_man,
    input  wire       bit_pin,
    input  wire       bit_clear,
    output wire       rise,
    output wire       fall,
    output wire       any_edge,
    output wire       nrzi_bit,
    output wire       stuff_drop,
    output wire       stuff_err,
    output wire       man_bit,
    output wire       man_viol,
    output wire       maj_bit,
    output wire [2:0] ones_run
);
  reg       prev;
  reg       nrzi_prev;
  reg [2:0] ones;
  reg       drop_q;
  reg       err_q;
  reg [3:0] os_cnt;
  reg [3:0] os_ones;
  reg       man_phase;
  reg       man_first;
  reg       maj_hold;

  wire [3:0] osr_n;
  assign osr_n = (osr_cfg == 3'd0) ? 4'd1 :
                 (osr_cfg == 3'd1) ? 4'd2 :
                 (osr_cfg == 3'd2) ? 4'd4 : 4'd8;

  assign rise     = sample_en &&  pin_sample && !prev;
  assign fall     = sample_en && !pin_sample &&  prev;
  assign any_edge = rise || fall;

  // NRZI: no transition since the last strobed bit is a 1.
  assign nrzi_bit   = (bit_pin == nrzi_prev);
  // Both flags describe the most recent strobed NRZI bit.
  assign stuff_drop = drop_q;
  assign stuff_err  = err_q;
  assign ones_run   = ones;
  // IEEE 802.3: the second half of the bit cell carries the true data value.
  assign man_bit  = bit_pin;
  assign man_viol = man_phase && (man_first == bit_pin);
  assign maj_bit  = maj_hold;

  always @(posedge clk) begin
    if (!rst_n || clear) begin
      prev     <= 1'b0;
      os_cnt   <= 4'd0;
      os_ones  <= 4'd0;
      maj_hold <= 1'b0;
    end else if (sample_en) begin
      prev <= pin_sample;
      if (os_cnt + 4'd1 >= osr_n) begin
        maj_hold <= ((os_ones + {3'd0, pin_sample}) > {1'b0, osr_n[3:1]});
        os_cnt   <= 4'd0;
        os_ones  <= 4'd0;
      end else begin
        os_cnt  <= os_cnt + 4'd1;
        os_ones <= os_ones + {3'd0, pin_sample};
      end
    end
  end

  always @(posedge clk) begin
    if (!rst_n || bit_clear) begin
      nrzi_prev <= 1'b0;
      ones      <= 3'd0;
      drop_q    <= 1'b0;
      err_q     <= 1'b0;
      man_phase <= 1'b0;
      man_first <= 1'b0;
    end else if (bit_strobe && bit_man) begin
      man_phase <= !man_phase;
      man_first <= bit_pin;
    end else if (bit_strobe) begin
      nrzi_prev <= bit_pin;
      drop_q    <= (ones >= 3'd6);
      err_q     <= (ones >= 3'd6) && nrzi_bit;
      ones      <= !nrzi_bit ? 3'd0 : ((ones == 3'd7) ? 3'd7 : (ones + 3'd1));
    end
  end

`ifdef FORMAL
  always @(posedge clk) begin
    if (rst_n && !clear) begin
      assert (osr_n == 4'd1 || osr_n == 4'd2 || osr_n == 4'd4 || osr_n == 4'd8);
      assert (!(rise && fall));
    end
  end
`endif
endmodule
