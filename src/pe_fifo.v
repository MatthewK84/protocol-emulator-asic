`timescale 1ns / 1ps
// Depth-4, 8-bit FIFO. Push when full and pop when empty are ignored.
`default_nettype none

module pe_fifo (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       push,
    input  wire       pop,
    input  wire [7:0] din,
    output wire [7:0] dout,
    output wire       empty,
    output wire       full,
    output wire [2:0] level
);
  localparam [2:0] DEPTH = 3'd4;

  reg [7:0] mem0;
  reg [7:0] mem1;
  reg [7:0] mem2;
  reg [7:0] mem3;
  reg [1:0] wr_ptr;
  reg [1:0] rd_ptr;
  reg [2:0] count;

  wire do_push;
  wire do_pop;

  assign empty   = (count == 3'd0);
  assign full    = (count == DEPTH);
  assign level   = count;
  assign do_push = push && !full;
  assign do_pop  = pop && !empty;

  assign dout = (rd_ptr == 2'd0) ? mem0 :
                (rd_ptr == 2'd1) ? mem1 :
                (rd_ptr == 2'd2) ? mem2 : mem3;

  always @(posedge clk) begin
    if (!rst_n) begin
      mem0   <= 8'd0;
      mem1   <= 8'd0;
      mem2   <= 8'd0;
      mem3   <= 8'd0;
      wr_ptr <= 2'd0;
      rd_ptr <= 2'd0;
      count  <= 3'd0;
    end else begin
      if (do_push) begin
        case (wr_ptr)
          2'd0: mem0 <= din;
          2'd1: mem1 <= din;
          2'd2: mem2 <= din;
          default: mem3 <= din;
        endcase
        wr_ptr <= wr_ptr + 2'd1;
      end
      if (do_pop) begin
        rd_ptr <= rd_ptr + 2'd1;
      end
      if (do_push && !do_pop) begin
        count <= count + 3'd1;
      end else if (!do_push && do_pop) begin
        count <= count - 3'd1;
      end
    end
  end

`ifdef FORMAL
  reg f_past_valid;
  initial f_past_valid = 1'b0;
  initial assume (!rst_n);
  always @(posedge clk) begin
    f_past_valid <= 1'b1;
    if (rst_n) begin
      assert (count <= DEPTH);
      assert (empty == (count == 3'd0));
      assert (full == (count == DEPTH));
      assert (!(empty && full));
    end
    if (f_past_valid && !$past(rst_n)) begin
      assert (count == 3'd0);
    end
  end
`endif
endmodule
