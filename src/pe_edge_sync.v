`timescale 1ns / 1ps
// Stretch-protocol helper: edge history, NRZI, USB-style stuff count,
// Manchester mid-bit sample, and majority oversample. Not a protocol FSM.
`default_nettype none

module pe_edge_sync (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       sample_en,
    input  wire       pin_sample,
    input  wire       clear,
    input  wire [2:0] osr_cfg,
    output wire       rise,
    output wire       fall,
    output wire       any_edge,
    output wire       nrzi_bit,
    output wire       stuff_err,
    output wire       man_bit,
    output wire       maj_bit,
    output wire [2:0] ones_run
);
  reg       prev;
  reg       nrzi_prev;
  reg [2:0] ones;
  reg [3:0] os_cnt;
  reg [3:0] os_ones;
  reg       man_phase;
  reg       man_first;
  reg       maj_hold;
  reg       man_hold;

  wire [3:0] osr_n;
  assign osr_n = (osr_cfg == 3'd0) ? 4'd1 :
                 (osr_cfg == 3'd1) ? 4'd2 :
                 (osr_cfg == 3'd2) ? 4'd4 : 4'd8;

  assign rise     = sample_en &&  pin_sample && !prev;
  assign fall     = sample_en && !pin_sample &&  prev;
  assign any_edge = rise || fall;
  assign nrzi_bit = (pin_sample == nrzi_prev) ? 1'b1 : 1'b0;
  assign stuff_err = (ones >= 3'd6) && pin_sample;
  assign ones_run = ones;
  assign man_bit  = man_hold;
  assign maj_bit  = maj_hold;

  always @(posedge clk) begin
    if (!rst_n || clear) begin
      prev      <= 1'b0;
      nrzi_prev <= 1'b0;
      ones      <= 3'd0;
      os_cnt    <= 4'd0;
      os_ones   <= 4'd0;
      man_phase <= 1'b0;
      man_first <= 1'b0;
      maj_hold  <= 1'b0;
      man_hold  <= 1'b0;
    end else if (sample_en) begin
      prev      <= pin_sample;
      nrzi_prev <= pin_sample;
      if (pin_sample) begin
        if (ones != 3'd7) begin
          ones <= ones + 3'd1;
        end
      end else begin
        ones <= 3'd0;
      end

      if (os_cnt + 4'd1 >= osr_n) begin
        maj_hold <= ((os_ones + {3'd0, pin_sample}) > {1'b0, osr_n[3:1]});
        os_cnt   <= 4'd0;
        os_ones  <= 4'd0;
      end else begin
        os_cnt  <= os_cnt + 4'd1;
        os_ones <= os_ones + {3'd0, pin_sample};
      end

      if (!man_phase) begin
        man_first <= pin_sample;
        man_phase <= 1'b1;
      end else begin
        man_hold  <= man_first; // IEEE 802.3: first half is the data bit
        man_phase <= 1'b0;
      end
    end
  end

`ifdef FORMAL
  always @(posedge clk) begin
    if (rst_n && !clear) begin
      assert (ones <= 3'd7);
      assert (osr_n == 4'd1 || osr_n == 4'd2 || osr_n == 4'd4 || osr_n == 4'd8);
    end
    if (!rst_n) begin
      assert (ones == 3'd0);
    end
  end
`endif
endmodule
