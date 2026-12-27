// Packet buffer: any byte that goes in comes out once, unchanged, and in its turn.
// One byte is followed from its write to its exit. Its address and the moment it is
// picked are free, so the result holds for every byte. The macros are sram_abs.v.
`default_nettype none
module pktbuf_props (
    input wire clk, input wire rst_n, input wire clear, input wire enable,
    input wire [7:0] start_level, input wire flush,
    input wire in_valid, input wire [7:0] in_data, input wire out_ready,
    input wire pick
);
  wire        in_ready, out_valid;
  wire [7:0]  out_data;
  wire [10:0] level;
  pe_pktbuf dut (.clk(clk), .rst_n(rst_n), .clear(clear), .enable(enable),
                 .start_level(start_level), .flush(flush), .in_valid(in_valid),
                 .in_data(in_data), .in_ready(in_ready), .out_valid(out_valid),
                 .out_data(out_data), .out_ready(out_ready), .level(level));

  (* hierconn *) wire [10:0] \dut.wr_ptr ;
  (* hierconn *) wire [10:0] \dut.rd_ptr ;
  (* hierconn *) wire [10:0] \dut.stored ;
  (* hierconn *) wire        \dut.reading ;
  (* hierconn *) wire [1:0]  \dut.rd_bank ;
  (* hierconn *) wire        \dut.rd_byte ;
  (* hierconn *) wire [15:0] \dut.rd_word ;
  (* hierconn *) wire        \dut.may_read ;
  (* hierconn *) wire        \dut.men_q ;
  (* hierconn *) wire [7:0]  \dut.sram0.track ;
  (* hierconn *) wire [7:0]  \dut.sram1.track ;
  (* hierconn *) wire [7:0]  \dut.sram2.track ;
  (* hierconn *) wire [15:0] \dut.sram0.word ;
  (* hierconn *) wire [15:0] \dut.sram1.word ;
  (* hierconn *) wire [15:0] \dut.sram2.word ;

  // The byte address under test. Each macro tracks the word it sits in.
  (* anyconst *) reg [10:0] spot;
  always @(*) begin
    assume (spot < 11'd1536);
    assume (\dut.sram0.track == spot[8:1]);
    assume (\dut.sram1.track == spot[8:1]);
    assume (\dut.sram2.track == spot[8:1]);
  end
  wire [15:0] held_word = (spot[10:9] == 2'd0) ? \dut.sram0.word :
                          (spot[10:9] == 2'd1) ? \dut.sram1.word : \dut.sram2.word ;
  wire [7:0]  held   = spot[0] ? held_word[15:8] : held_word[7:0];
  wire [7:0]  moving = \dut.rd_byte ? \dut.rd_word [15:8] : \dut.rd_word [7:0];

  wire        push  = in_valid && in_ready;
  wire        pop   = out_valid && out_ready;
  wire        ahead_one = \dut.reading || out_valid;     // a byte has left the macros
  wire [11:0] gap   = (spot >= \dut.rd_ptr ) ? spot - \dut.rd_ptr
                                             : spot + 12'd1536 - \dut.rd_ptr ;

  reg [10:0] count;        // bytes inside
  reg        follow;       // the picked byte is inside
  reg [7:0]  value;
  reg [10:0] turn;         // pops before its own
  reg [2:0]  waited;       // clocks in which a byte could have come out
  always @(posedge clk) begin
    if (!rst_n || clear) begin
      count  <= 11'd0;
      follow <= 1'b0;
      waited <= 3'd0;
    end else begin
      count <= count + {10'd0, push} - {10'd0, pop};
      if (push && pick && !follow && (\dut.wr_ptr == spot)) begin
        follow <= 1'b1;
        value  <= in_data;
        turn   <= count - {10'd0, pop};
      end else if (follow && pop) begin
        follow <= (turn != 11'd0);
        turn   <= turn - 11'd1;
      end
      waited <= (enable && !push && !out_valid && \dut.may_read && (count != 11'd0) &&
                 \dut.men_q ) ? waited + 3'd1 : 3'd0;
    end
  end

  reg live;
  initial live = 1'b0;
  always @(*) if (!live) assume (!rst_n);
  always @(posedge clk) begin
    live <= 1'b1;
    if (live) begin
      assert (level == count);
      assert (count <= 11'd1537);
      assert (in_ready || !enable || clear || !\dut.men_q || (count >= 11'd1536));
      // Never stuck: a waiting byte is on its way after one clock and out after two.
      assert (waited <= 3'd2);
      if (waited == 3'd1) assert (\dut.reading );
      if (waited == 3'd2) assert (out_valid);
      if (follow) begin
        assert (turn < count);
        if (turn != 11'd0 || !ahead_one) begin
          assert (gap + {11'd0, ahead_one} == {1'b0, turn});
          assert (gap < {1'b0, \dut.stored });
          assert (held == value);
        end else if (\dut.reading ) begin
          assert (moving == value);
        end else begin
          assert (out_data == value);
        end
      end
    end
    // Nothing leaves the macros before the start level or the end of the burst.
    if (live && $past(live) && $past(!\dut.may_read )) assert (!\dut.reading );
  end
endmodule
