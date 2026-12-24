`timescale 1ns / 1ps
// Frame-latency monitor. Start and stop are single-cycle pulses.
// Latency is the rising-edge count from start to stop. Min/max track jitter.
`default_nettype none

module pe_latmon (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        start,
    input  wire        stop,
    input  wire        fifo_stall,
    output reg  [15:0] last,
    output reg  [15:0] min_lat,
    output reg  [15:0] max_lat,
    output reg  [15:0] frames,
    output reg  [15:0] stall_cycles,
    output wire        busy,
    output wire        jitter
);
  reg        active;
  reg [15:0] cnt;
  wire [15:0] sample;

  assign busy   = active;
  assign jitter = (frames >= 16'd2) && (min_lat != max_lat);
  assign sample = (cnt == 16'hFFFF) ? 16'hFFFF : (cnt + 16'd1);

  always @(posedge clk) begin
    if (!rst_n) begin
      active       <= 1'b0;
      cnt          <= 16'd0;
      last         <= 16'd0;
      min_lat      <= 16'hFFFF;
      max_lat      <= 16'd0;
      frames       <= 16'd0;
      stall_cycles <= 16'd0;
    end else begin
      if (fifo_stall && (stall_cycles != 16'hFFFF)) begin
        stall_cycles <= stall_cycles + 16'd1;
      end

      if (!active && start) begin
        if (stop) begin
          active  <= 1'b0;
          last    <= 16'd0;
          if ((frames == 16'd0) || (min_lat != 16'd0)) begin
            min_lat <= 16'd0;
          end
          if (frames == 16'd0) begin
            max_lat <= 16'd0;
          end
          if (frames != 16'hFFFF) begin
            frames <= frames + 16'd1;
          end
        end else begin
          active <= 1'b1;
          cnt    <= 16'd0;
        end
      end else if (active && stop) begin
        active <= 1'b0;
        last   <= sample;
        if ((frames == 16'd0) || (sample < min_lat)) begin
          min_lat <= sample;
        end
        if ((frames == 16'd0) || (sample > max_lat)) begin
          max_lat <= sample;
        end
        if (frames != 16'hFFFF) begin
          frames <= frames + 16'd1;
        end
      end else if (active && (cnt != 16'hFFFF)) begin
        cnt <= cnt + 16'd1;
      end
    end
  end

`ifdef FORMAL
  reg f_past_valid;
  initial f_past_valid = 1'b0;
  initial assume (!rst_n);
  always @(posedge clk) begin
    f_past_valid <= 1'b1;
    if (f_past_valid && !$past(rst_n)) begin
      assert (frames == 16'd0);
      assert (stall_cycles == 16'd0);
      assert (active == 1'b0);
      assert (min_lat == 16'hFFFF);
    end
    if (rst_n && (frames >= 16'd1)) begin
      assert (min_lat <= max_lat);
      assert (last >= min_lat);
      assert (last <= max_lat);
    end
    if (rst_n) begin
      assert (busy == active);
      assert (jitter == ((frames >= 16'd2) && (min_lat != max_lat)));
    end
  end
`endif
endmodule
