`timescale 1ns / 1ps
// Packet buffer: a 1536-byte queue in three 256 x 16 single-port SRAM macros,
// plus one output byte in a register.
// The macros do one access per clock. A write goes first; reads refill the output
// register in between. Each side moves a byte at most every few dozen clocks.
//
// With start_level set, the queue holds its bytes until start_level * 8 of them are
// stored or the sender pulses flush. It then stays open until it has run empty.
`default_nettype none

module pe_pktbuf (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        clear,
    input  wire        enable,
    input  wire [7:0]  start_level,
    input  wire        flush,
    input  wire        in_valid,
    input  wire [7:0]  in_data,
    output wire        in_ready,
    output reg         out_valid,
    output reg  [7:0]  out_data,
    input  wire        out_ready,
    output wire [10:0] level
);
  localparam [10:0] BYTES = 11'd1536;
  localparam [10:0] LAST  = 11'd1535;

  reg         men_q;     // keeps the macros idle until reset has been released
  reg  [10:0] wr_ptr;    // {bank, word, byte}
  reg  [10:0] rd_ptr;
  reg  [10:0] stored;    // bytes in the macros
  reg         reading;   // a macro output is due this clock
  reg  [1:0]  rd_bank;
  reg         rd_byte;
  reg         open;

  wire        drained  = (stored == 11'd0) && !reading && !out_valid;
  wire        may_read = open || (start_level == 8'd0);
  wire        write    = in_valid && in_ready;
  wire        read     = enable && men_q && may_read && !write && !clear &&
                         !reading && !out_valid && (stored != 11'd0);
  wire [1:0]  bank_no  = write ? wr_ptr[10:9] : rd_ptr[10:9];
  wire [7:0]  word     = write ? wr_ptr[8:1] : rd_ptr[8:1];
  wire [15:0] bit_mask = wr_ptr[0] ? 16'hFF00 : 16'h00FF;
  wire [2:0]  bank     = {bank_no == 2'd2, bank_no == 2'd1, bank_no == 2'd0};
  wire [2:0]  bank_wr  = write ? bank : 3'd0;
  wire [2:0]  bank_rd  = read ? bank : 3'd0;
  wire [15:0] dout0;
  wire [15:0] dout1;
  wire [15:0] dout2;
  wire [15:0] rd_word  = (rd_bank == 2'd0) ? dout0 : (rd_bank == 2'd1) ? dout1 : dout2;

  assign in_ready = enable && men_q && !clear && (stored != BYTES);
  assign level    = stored + {10'd0, reading || out_valid};

  always @(posedge clk) begin
    if (!rst_n) begin
      men_q <= 1'b0;
    end else begin
      men_q <= 1'b1;
    end
  end

  always @(posedge clk) begin
    if (!rst_n || clear) begin
      wr_ptr <= 11'd0;
      rd_ptr <= 11'd0;
      stored <= 11'd0;
      open   <= 1'b0;
    end else begin
      if (write) begin
        wr_ptr <= (wr_ptr == LAST) ? 11'd0 : wr_ptr + 11'd1;
        stored <= stored + 11'd1;
      end else if (read) begin
        rd_ptr <= (rd_ptr == LAST) ? 11'd0 : rd_ptr + 11'd1;
        stored <= stored - 11'd1;
      end
      if (drained) begin
        open <= 1'b0;
      end else if (flush || (stored[10:3] >= start_level)) begin
        open <= 1'b1;
      end
    end
  end

  always @(posedge clk) begin
    if (!rst_n || clear) begin
      reading   <= 1'b0;
      rd_bank   <= 2'd0;
      rd_byte   <= 1'b0;
      out_valid <= 1'b0;
      out_data  <= 8'd0;
    end else begin
      reading <= read;
      if (read) begin
        rd_bank <= rd_ptr[10:9];
        rd_byte <= rd_ptr[0];
      end
      if (reading) begin
        out_valid <= 1'b1;
        out_data  <= rd_byte ? rd_word[15:8] : rd_word[7:0];
      end else if (out_ready) begin
        out_valid <= 1'b0;
      end
    end
  end

  // Instance names are referenced by MACROS in src/config.json.
  RM_IHPSG13_1P_256x16_c2_bm_bist sram0 (
      .A_CLK(clk),
      .A_MEN(men_q),
      .A_WEN(bank_wr[0]),
      .A_REN(bank_rd[0]),
      .A_ADDR(word),
      .A_DIN({in_data, in_data}),
      .A_DLY(1'b1),
      .A_DOUT(dout0),
      .A_BM(bit_mask),
      .A_BIST_CLK(1'b0),
      .A_BIST_EN(1'b0),
      .A_BIST_MEN(1'b0),
      .A_BIST_WEN(1'b0),
      .A_BIST_REN(1'b0),
      .A_BIST_ADDR(8'd0),
      .A_BIST_DIN(16'd0),
      .A_BIST_BM(16'd0)
  );

  RM_IHPSG13_1P_256x16_c2_bm_bist sram1 (
      .A_CLK(clk),
      .A_MEN(men_q),
      .A_WEN(bank_wr[1]),
      .A_REN(bank_rd[1]),
      .A_ADDR(word),
      .A_DIN({in_data, in_data}),
      .A_DLY(1'b1),
      .A_DOUT(dout1),
      .A_BM(bit_mask),
      .A_BIST_CLK(1'b0),
      .A_BIST_EN(1'b0),
      .A_BIST_MEN(1'b0),
      .A_BIST_WEN(1'b0),
      .A_BIST_REN(1'b0),
      .A_BIST_ADDR(8'd0),
      .A_BIST_DIN(16'd0),
      .A_BIST_BM(16'd0)
  );

  RM_IHPSG13_1P_256x16_c2_bm_bist sram2 (
      .A_CLK(clk),
      .A_MEN(men_q),
      .A_WEN(bank_wr[2]),
      .A_REN(bank_rd[2]),
      .A_ADDR(word),
      .A_DIN({in_data, in_data}),
      .A_DLY(1'b1),
      .A_DOUT(dout2),
      .A_BM(bit_mask),
      .A_BIST_CLK(1'b0),
      .A_BIST_EN(1'b0),
      .A_BIST_MEN(1'b0),
      .A_BIST_WEN(1'b0),
      .A_BIST_REN(1'b0),
      .A_BIST_ADDR(8'd0),
      .A_BIST_DIN(16'd0),
      .A_BIST_BM(16'd0)
  );

`ifdef FORMAL
  reg f_past_valid;
  initial f_past_valid = 1'b0;
  always @(posedge clk) f_past_valid <= 1'b1;

  initial assume (!rst_n);
  always @(posedge clk) begin
    if (rst_n) begin
      assert (stored <= BYTES);
      assert (wr_ptr <= LAST);
      assert (rd_ptr <= LAST);
      assert (!(reading && out_valid));
      // The pointers and the count must always tell the same story.
      assert (({1'b0, wr_ptr} == {1'b0, rd_ptr} + {1'b0, stored}) ||
              ({1'b0, wr_ptr} + {1'b0, BYTES} == {1'b0, rd_ptr} + {1'b0, stored}));
    end
    if (f_past_valid && $past(rst_n) && rst_n && $past(out_valid && !out_ready && !clear)) begin
      assert (out_valid);
      assert (out_data == $past(out_data));
    end
  end
`endif
endmodule
