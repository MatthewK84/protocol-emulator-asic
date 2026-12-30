// SPDX-License-Identifier: Apache-2.0
// Shows the board's own signals on its lights, to find out why zybo_top stays blue.
//   LD0, LD1, LD2 = SW0, SW1, BTN0, straight from the pins with no clock
//   LD3 blinks about twice a second while the 125 MHz clock runs
//   LD6 red = no 60 MHz clock, green = steady, blue = back after dropping out
`timescale 1ns / 1ps
`default_nettype none

module board_check #(
    parameter integer BLINK_BIT = 25
) (
    input  wire       sysclk,
    input  wire [0:0] btn,
    input  wire [1:0] sw,
    output wire [3:0] led,
    output wire       led6_r,
    output wire       led6_g,
    output wire       led6_b,
    output wire       eth_rst_b
);
  // As in zybo_top: sysclk comes from the Ethernet PHY and stops while it is in reset.
  assign eth_rst_b = 1'b1;

  wire clk_fb, locked;

  // The settings of zybo_top at 60 MHz.
  MMCME2_BASE #(
      .CLKIN1_PERIOD(8.0),
      .DIVCLK_DIVIDE(5),
      .CLKFBOUT_MULT_F(36.0),
      .CLKOUT0_DIVIDE_F(15.0)
  ) u_mmcm (
      .CLKIN1(sysclk),
      .CLKFBIN(clk_fb),
      .CLKFBOUT(clk_fb),
      .CLKFBOUTB(),
      .CLKOUT0(),
      .CLKOUT0B(),
      .CLKOUT1(),
      .CLKOUT1B(),
      .CLKOUT2(),
      .CLKOUT2B(),
      .CLKOUT3(),
      .CLKOUT3B(),
      .CLKOUT4(),
      .CLKOUT5(),
      .CLKOUT6(),
      .LOCKED(locked),
      .PWRDWN(1'b0),
      .RST(1'b0)
  );

  reg [BLINK_BIT:0] count = {(BLINK_BIT + 1){1'b0}};
  (* ASYNC_REG = "TRUE" *) reg [1:0] lock_sync = 2'b00;
  reg was_locked = 1'b0;
  reg dropped = 1'b0;
  always @(posedge sysclk) begin
    count <= count + {{BLINK_BIT{1'b0}}, 1'b1};
    lock_sync <= {lock_sync[0], locked};
    was_locked <= was_locked || lock_sync[1];
    dropped <= dropped || (was_locked && !lock_sync[1]);
  end

  assign led = {count[BLINK_BIT], btn[0], sw};
  assign led6_r = !locked;
  assign led6_g = locked && !dropped;
  assign led6_b = locked && dropped;
endmodule
`default_nettype wire
