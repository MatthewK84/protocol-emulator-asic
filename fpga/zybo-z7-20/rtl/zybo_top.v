// SPDX-License-Identifier: Apache-2.0
// Zybo Z7-20 wrapper around the unmodified chip top.
//   sw[0] = 0  built-in loopback self-test drives the host port
//   sw[0] = 1  an external 3.3 V SPI host drives it through Pmod JB
//   sw[1] = 1  repeat the self-test until it fails
//   btn[0]     reset (restarts the self-test)
// Pmod JE carries uio[7:0]. Loopback needs JE1-JE7 and JE2-JE3.
// Test 7 moves uio[1:0] from JE to the I2C bus of the audio codec on the board.
`timescale 1ns / 1ps
`default_nettype none

module zybo_top #(
    // 900 MHz VCO: 15 gives 60 MHz, 27 gives 33.33 MHz.
    parameter integer CLK_DIV = 15,
    parameter ROM_FILE = "selftest.hex"
) (
    input  wire       sysclk,
    input  wire [0:0] btn,
    input  wire [1:0] sw,
    output wire [3:0] led,
    output wire       led6_r,
    output wire       led6_g,
    output wire       led6_b,
    output wire       eth_rst_b,
    inout  wire [7:0] je,
    input  wire       jb_sck,
    input  wire       jb_cs_n,
    input  wire       jb_mosi,
    output wire       jb_miso,
    input  wire       jb_run,
    input  wire       jb_step,
    input  wire       jb_ext_trig,
    output wire       jb_ready,
    output wire       ac_mclk,
    output wire       ac_muten,
    inout  wire       ac_scl,
    inout  wire       ac_sda
);
  // sysclk comes from the Ethernet PHY and stops while the PHY is in reset.
  assign eth_rst_b = 1'b1;

  wire clk_mmcm, clk, clk_fb, locked, codec_mmcm;

  MMCME2_BASE #(
      .CLKIN1_PERIOD(8.0),
      .DIVCLK_DIVIDE(5),
      .CLKFBOUT_MULT_F(36.0),
      .CLKOUT0_DIVIDE_F(CLK_DIV),
      .CLKOUT1_DIVIDE(75)
  ) u_mmcm (
      .CLKIN1(sysclk),
      .CLKFBIN(clk_fb),
      .CLKFBOUT(clk_fb),
      .CLKFBOUTB(),
      .CLKOUT0(clk_mmcm),
      .CLKOUT0B(),
      .CLKOUT1(codec_mmcm),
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
  BUFG u_bufg (.I(clk_mmcm), .O(clk));

  // 12 MHz for the codec. Its outputs stay muted: only its registers are used.
  BUFG u_codec_bufg (.I(codec_mmcm), .O(ac_mclk));
  assign ac_muten = 1'b0;

  // Reset on power-up, on loss of lock, and while BTN0 is held (about 1 ms more).
  (* ASYNC_REG = "TRUE" *) reg [1:0] stop_sync = 2'b11;
  (* ASYNC_REG = "TRUE" *) reg [1:0] ext_sync = 2'b00;
  (* ASYNC_REG = "TRUE" *) reg [1:0] rep_sync = 2'b00;
  reg [15:0] rst_count = 16'd0;
  reg        rst = 1'b1;
  always @(posedge clk) begin
    stop_sync <= {stop_sync[0], btn[0] || !locked};
    ext_sync <= {ext_sync[0], sw[0]};
    rep_sync <= {rep_sync[0], sw[1]};
    rst_count <= stop_sync[1] ? 16'd0 : rst_count + {15'd0, rst};
    rst <= stop_sync[1] || (rst && rst_count != 16'hFFFF);
  end
  wire external = ext_sync[1];

  wire       st_rst_n, st_sck, st_cs_n, st_mosi, st_run, st_pass, st_fail;
  wire [3:0] st_test;
  wire [15:0] st_passes;
  (* mark_debug = "true" *) wire [7:0] ui, uo, uio_in, uio_out, uio_oe;

  selftest #(.ROM_FILE(ROM_FILE)) u_selftest (
      .clk(clk),
      .rst(rst || external),
      .repeat_en(rep_sync[1]),
      .uo(uo),
      .chip_rst_n(st_rst_n),
      .sck(st_sck),
      .cs_n(st_cs_n),
      .mosi(st_mosi),
      .run(st_run),
      .test(st_test),
      .pass(st_pass),
      .fail(st_fail),
      .passes(st_passes)
  );

  assign ui = external
      ? {2'b00, jb_ext_trig, jb_step, jb_run, jb_mosi, jb_cs_n, jb_sck}
      : {4'b0000, st_run, st_mosi, st_cs_n, st_sck};

  tt_um_matthewk84_dual_pin_cpu u_chip (
      .ui_in(ui),
      .uo_out(uo),
      .uio_in(uio_in),
      .uio_out(uio_out),
      .uio_oe(uio_oe),
      .ena(1'b1),
      .clk(clk),
      .rst_n(external ? !rst : st_rst_n)
  );

  // The chip changes test while it is in reset, so the pins move with every driver off.
  wire codec = !external && st_test == 4'd7;

  genvar i;
  generate
    for (i = 0; i < 8; i = i + 1) begin : g_pin
      wire to_codec = codec && i < 2;
      assign je[i] = (uio_oe[i] && !to_codec) ? uio_out[i] : 1'bz;
      assign uio_in[i] = to_codec ? (i == 0 ? ac_scl : ac_sda) : je[i];
    end
  endgenerate

  assign ac_scl = (codec && uio_oe[0] && !uio_out[0]) ? 1'b0 : 1'bz;
  assign ac_sda = (codec && uio_oe[1] && !uio_out[1]) ? 1'b0 : 1'bz;

  assign jb_miso = uo[0];
  assign jb_ready = uo[1];

  // Self-test: number of the current or failed test, then the pass count when
  // repeating. External host: TRIG_ANY, L1_HALTED, L0_HALTED, READY.
  wire repeating = rep_sync[1] && st_pass && !st_fail;
  assign led = external ? {uo[6], uo[3], uo[2], uo[1]} : (repeating ? st_passes[13:10] : st_test);
  assign led6_r = !external && st_fail;
  assign led6_g = !external && st_pass && !st_fail;
  assign led6_b = external || !(st_pass || st_fail);
endmodule
`default_nettype wire
