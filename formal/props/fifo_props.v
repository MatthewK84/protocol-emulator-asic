// FIFO: a shift-register model of the queue must agree with the pointer FIFO.
// Proves no overflow, no underflow, no loss, no duplication, and byte order.
`default_nettype none
module fifo_props (
    input wire clk, input wire rst_n, input wire push, input wire pop,
    input wire [7:0] din
);
  wire [7:0] dout;
  wire       empty, full;
  wire [2:0] level;
  pe_fifo dut (.clk(clk), .rst_n(rst_n), .push(push), .pop(pop), .din(din),
               .dout(dout), .empty(empty), .full(full), .level(level));

  (* hierconn *) wire [7:0] \dut.mem0 ;
  (* hierconn *) wire [7:0] \dut.mem1 ;
  (* hierconn *) wire [7:0] \dut.mem2 ;
  (* hierconn *) wire [7:0] \dut.mem3 ;
  (* hierconn *) wire [1:0] \dut.wr_ptr ;
  (* hierconn *) wire [1:0] \dut.rd_ptr ;
  wire [31:0] mem = {\dut.mem3 , \dut.mem2 , \dut.mem1 , \dut.mem0 };
  wire [1:0]  rd  = \dut.rd_ptr ;
  wire [1:0]  wr  = \dut.wr_ptr ;

  reg  [31:0] q;       // oldest byte in q[7:0]
  reg  [2:0]  n;
  wire        take    = pop && (n != 3'd0);
  wire        put     = push && (n != 3'd4);
  wire [31:0] shifted = take ? {8'd0, q[31:8]} : q;
  wire [2:0]  left    = take ? (n - 3'd1) : n;
  integer i;

  always @(posedge clk) begin
    if (!rst_n) begin
      q <= 32'd0;
      n <= 3'd0;
    end else begin
      q <= shifted;
      if (put) q[8*left[1:0] +: 8] <= din;
      n <= left + {2'd0, put};
    end
  end

  // The first clock is a reset clock.
  reg live;
  initial live = 1'b0;
  always @(*) if (!live) assume (!rst_n);
  always @(posedge clk) begin
    live <= 1'b1;
    if (live) begin
      assert (n <= 3'd4);
      assert (level == n);
      assert (empty == (n == 3'd0));
      assert (full == (n == 3'd4));
      assert (wr == rd + n[1:0]);
      for (i = 0; i < 4; i = i + 1) begin
        if (i < n) assert (mem[8*((rd + i[1:0]) & 2'd3) +: 8] == q[8*i +: 8]);
      end
      if (n != 3'd0) assert (dout == q[7:0]);
    end
  end
endmodule
