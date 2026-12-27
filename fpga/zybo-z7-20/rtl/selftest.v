// SPDX-License-Identifier: Apache-2.0
// Drives the chip's host port from a script ROM and checks the replies.
// selftest.py writes the ROM. One word is {op[3:0], a[7:0], b[7:0]}.
`timescale 1ns / 1ps
`default_nettype none

module selftest #(
    parameter ROM_FILE = "selftest.hex",
    parameter integer PHASE = 4  // clocks per SCK phase, minus one
) (
    input  wire       clk,
    input  wire       rst,
    input  wire       repeat_en,
    input  wire [7:0] uo,
    output reg        chip_rst_n,
    output reg        sck,
    output reg        cs_n,
    output reg        mosi,
    output reg        run,
    output reg  [3:0] test,
    output reg        pass,
    output reg        fail,
    output reg [15:0] passes
);
  localparam integer DEPTH = 4096;
  localparam [3:0] OP_END = 4'd0;     // a = number of tests; passes only if the last one ran
  localparam [3:0] OP_TEST = 4'd1;    // a = test number; resets the chip
  localparam [3:0] OP_SEND = 4'd2;    // a[0] = last byte of frame, b = byte
  localparam [3:0] OP_EXPECT = 4'd3;  // as SEND, but b is the expected reply
  localparam [3:0] OP_RUN = 4'd4;     // b[0] = HOST_RUN
  localparam [3:0] OP_WAIT = 4'd5;    // wait for (uo & a) == b

  localparam [2:0] S_FETCH = 3'd0;
  localparam [2:0] S_DECODE = 3'd1;
  localparam [2:0] S_HOLD = 3'd2;
  localparam [2:0] S_SHIFT = 3'd3;
  localparam [2:0] S_WAIT = 3'd4;
  localparam [2:0] S_DONE = 3'd5;

  (* rom_style = "block" *) reg [19:0] rom [0:DEPTH-1];
  initial $readmemh(ROM_FILE, rom);

  reg [2:0]  state;
  reg [11:0] pc;
  reg [19:0] word;
  reg [15:0] timer;
  reg [3:0]  half;     // SCK half periods sent in this byte
  reg [7:0]  shift;    // bits still to send
  reg [7:0]  reply;
  reg        check;

  wire [3:0] op = word[19:16];
  wire [7:0] arg_a = word[15:8];
  wire [7:0] arg_b = word[7:0];
  wire       timer_zero = timer == 16'd0;

  always @(posedge clk) word <= rom[pc];

  // A half period ends when the timer runs out. SCK rises on even halves.
  wire half_end = state == S_SHIFT && timer_zero;
  wire last_half = half == 4'd15;

  always @(posedge clk) begin
    if (rst) begin
      state <= S_FETCH;
      pc <= 12'd0;
      timer <= 16'd0;
      half <= 4'd0;
      shift <= 8'd0;
      reply <= 8'd0;
      check <= 1'b0;
      chip_rst_n <= 1'b0;
      sck <= 1'b0;
      cs_n <= 1'b1;
      mosi <= 1'b0;
      run <= 1'b0;
      test <= 4'd0;
      pass <= 1'b0;
      fail <= 1'b0;
      passes <= 16'd0;
    end else begin
      if (!timer_zero) timer <= timer - 16'd1;
      case (state)
        S_FETCH: state <= S_DECODE;
        S_DECODE: begin
          pc <= pc + 12'd1;
          state <= S_HOLD;
          timer <= 16'd16;
          case (op)
            OP_END: begin
              // An empty ROM reads as OP_END with a = 0 and must not pass.
              if (test != 4'd0 && test == arg_a[3:0]) begin
                pass <= 1'b1;
                if (passes != 16'hFFFF) passes <= passes + 16'd1;
                pc <= 12'd0;
                state <= repeat_en ? S_FETCH : S_DONE;
              end else begin
                fail <= 1'b1;
                state <= S_DONE;
              end
            end
            OP_TEST: begin
              test <= arg_a[3:0];
              chip_rst_n <= 1'b0;
            end
            OP_SEND, OP_EXPECT: begin
              cs_n <= 1'b0;
              check <= op == OP_EXPECT;
              shift <= op == OP_SEND ? {arg_b[6:0], 1'b0} : 8'd0;
              mosi <= op == OP_SEND && arg_b[7];
              half <= 4'd0;
              timer <= PHASE;
              state <= S_SHIFT;
            end
            OP_RUN: run <= arg_b[0];
            OP_WAIT: begin
              timer <= 16'hFFFF;
              state <= S_WAIT;
            end
            default: begin
              fail <= 1'b1;
              state <= S_DONE;
            end
          endcase
        end
        S_HOLD: begin
          if (timer == 16'd8) chip_rst_n <= 1'b1;
          if (timer_zero) state <= S_FETCH;
        end
        S_SHIFT:
        if (half_end) begin
          timer <= PHASE;
          half <= half + 4'd1;
          sck <= !half[0];
          if (half[0]) begin
            mosi <= shift[7];
            shift <= {shift[6:0], 1'b0};
            reply <= {reply[6:0], uo[0]};
          end
          if (last_half) begin
            // Leave one phase of quiet before CS rises or the next byte.
            cs_n <= word_last;
            timer <= 16'd16;
            state <= S_HOLD;
            if (check && {reply[6:0], uo[0]} != expected) begin
              fail <= 1'b1;
              state <= S_DONE;
            end
          end
        end
        S_WAIT:
        if ((uo & arg_a_q) == expected) begin
          timer <= 16'd16;
          state <= S_HOLD;
        end else if (timer_zero) begin
          fail <= 1'b1;
          state <= S_DONE;
        end
        default: run <= 1'b0;
      endcase
    end
  end

  // `word` moves on after S_DECODE, so keep the operands of the current step.
  reg [7:0] arg_a_q;
  reg [7:0] expected;
  always @(posedge clk) begin
    if (state == S_DECODE) begin
      arg_a_q <= arg_a;
      expected <= arg_b;
    end
  end
  wire word_last = arg_a_q[0];
endmodule
`default_nettype wire
