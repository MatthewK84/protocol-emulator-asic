// Watchdog: expiry comes after exactly the loaded number of ticks, never early,
// never late, and never before the first load.
`default_nettype none
module watchdog_props (
    input wire clk, input wire rst_n, input wire load, input wire tick,
    input wire [15:0] load_val
);
  wire        expired;
  wire [15:0] remain;
  pe_watchdog dut (.clk(clk), .rst_n(rst_n), .load(load), .tick(tick),
                   .load_val(load_val), .expired(expired), .remain(remain));

  (* hierconn *) wire [16:0] \dut.count ;
  (* hierconn *) wire        \dut.armed ;
  reg        loaded;
  reg [16:0] limit;   // programmed limit, 0 meaning 65536
  reg [16:0] ticks;   // ticks seen since the load, saturating at the limit

  always @(posedge clk) begin
    if (!rst_n) begin
      loaded <= 1'b0;
      limit  <= 17'd0;
      ticks  <= 17'd0;
    end else if (load) begin
      loaded <= 1'b1;
      limit  <= (load_val == 16'd0) ? 17'd65536 : {1'b0, load_val};
      ticks  <= 17'd0;
    end else if (tick && loaded && (ticks != limit)) begin
      ticks <= ticks + 17'd1;
    end
  end

  // The first clock is a reset clock.
  reg live;
  initial live = 1'b0;
  always @(*) if (!live) assume (!rst_n);
  always @(posedge clk) begin
    live <= 1'b1;
    if (live) begin
      assert (\dut.armed == loaded);
      assert (limit <= 17'd65536);
      assert (ticks <= limit);
      assert (\dut.count == limit - ticks);
      if (loaded) assert (limit != 17'd0);
      assert (expired == (loaded && (ticks == limit)));
    end
  end
endmodule
