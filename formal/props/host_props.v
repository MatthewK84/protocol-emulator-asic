// Host loader: one command does one thing, illegal traffic does nothing, and the
// SPI frame shape decides when each strobe may fire.
`default_nettype none
module host_props (
    input wire clk, input wire rst_n, input wire sck, input wire cs_n, input wire mosi,
    input wire [15:0] imem_rdata, input wire tx_full0, input wire tx_full1,
    input wire [7:0] rx_data0, input wire [7:0] rx_data1, input wire rx_empty0,
    input wire rx_empty1, input wire [7:0] status_byte, input wire [7:0] fault_byte,
    input wire [15:0] ts0, input wire [15:0] ts1,
    input wire [10:0] tx_level, input wire [11:0] rx_level
);
  wire miso, ready, imem_rsel, tx_flush, buf_cfg_we, cfg_we, cfg_lane, tx_push, tx_lane, rx_pop, rx_lane;
  wire start_pulse, halt_pulse, eng_rst_pulse, crc_we, crc_lane, edge_we, edge_lane;
  wire sticky_fault;
  wire [1:0]  imem_we;
  wire [3:0]  buf_ctrl;
  wire [7:0]  imem_addr, cfg_data, tx_data, edge_cfg, buf_start;
  wire [15:0] imem_wdata;
  wire [2:0]  cfg_idx;
  wire [1:0]  lane_mask, crc_field;
  wire [31:0] crc_word;
  host_loader dut (
      .clk(clk), .rst_n(rst_n), .sck(sck), .cs_n(cs_n), .mosi(mosi), .miso(miso),
      .ready(ready), .imem_we(imem_we), .imem_rsel(imem_rsel), .imem_addr(imem_addr),
      .imem_wdata(imem_wdata), .imem_rdata(imem_rdata), .cfg_we(cfg_we),
      .cfg_lane(cfg_lane), .cfg_idx(cfg_idx), .cfg_data(cfg_data),
      .tx_push(tx_push), .tx_lane(tx_lane), .tx_data(tx_data), .tx_flush(tx_flush), .buf_cfg_we(buf_cfg_we),
      .buf_ctrl(buf_ctrl), .buf_start(buf_start), .tx_level(tx_level),
      .rx_level(rx_level), .tx_full0(tx_full0),
      .tx_full1(tx_full1), .rx_pop(rx_pop), .rx_lane(rx_lane), .rx_data0(rx_data0),
      .rx_data1(rx_data1), .rx_empty0(rx_empty0), .rx_empty1(rx_empty1),
      .start_pulse(start_pulse), .halt_pulse(halt_pulse),
      .eng_rst_pulse(eng_rst_pulse), .lane_mask(lane_mask), .crc_we(crc_we),
      .crc_lane(crc_lane), .crc_field(crc_field), .crc_word(crc_word),
      .edge_we(edge_we), .edge_lane(edge_lane), .edge_cfg(edge_cfg),
      .status_byte(status_byte), .fault_byte(fault_byte), .ts0(ts0), .ts1(ts1),
      .sticky_fault(sticky_fault));

  (* hierconn *) wire       \dut.byte_stb ;
  (* hierconn *) wire [7:0] \dut.byte_in ;
  (* hierconn *) wire [2:0] \dut.byte_idx ;
  (* hierconn *) wire [7:0] \dut.cmd ;
  (* hierconn *) wire [7:0] \dut.b1 ;
  (* hierconn *) wire [7:0] \dut.b2 ;
  (* hierconn *) wire       \dut.burst_live ;
  (* hierconn *) wire [7:0] \dut.resp ;
  (* hierconn *) wire       \dut.cs_d ;
  (* hierconn *) wire [1:0] \dut.rd_imem_wait ;
  wire       byte_ok = \dut.byte_stb && !cs_n;
  wire [2:0] idx = \dut.byte_idx ;
  wire [7:0] cmd = \dut.cmd ;
  wire [7:0] cur = \dut.byte_in ;
  wire [3:0] strobes = (imem_we != 2'd0) + buf_cfg_we + cfg_we + tx_push + rx_pop + start_pulse +
                       halt_pulse + eng_rst_pulse + crc_we + edge_we;

  // Independent SPI receiver: count rising SCK edges inside one chip select.
  reg       sck_q;
  reg [2:0] bits;
  reg [7:0] shift;
  wire      edge_in = sck && !sck_q && !cs_n;
  always @(posedge clk) begin
    if (!rst_n) begin
      sck_q <= 1'b0;
      bits  <= 3'd0;
      shift <= 8'd0;
    end else begin
      sck_q <= sck;
      if (cs_n) begin
        bits  <= 3'd0;
        shift <= 8'd0;
      end else if (edge_in) begin
        bits  <= bits + 3'd1;
        shift <= {shift[6:0], mosi};
      end
    end
  end
  (* hierconn *) wire       \dut.sck_d ;
  (* hierconn *) wire [2:0] \dut.bit_cnt ;
  (* hierconn *) wire [7:0] \dut.rx_shift ;

  // The write commands that end on byte `idx` with these operands. A burst stays at 2.
  wire fires = byte_ok && (
      ((idx == 3'd0) && (cur == 8'h0A)) ||
      ((idx == 3'd3) && (cmd == 8'h02)) ||
      ((idx == 3'd3) && (cmd == 8'h04) && (\dut.b1 < 8'd2) && (\dut.b2 < 8'd8)) ||
      ((idx == 3'd4) && (cmd == 8'h13) && (\dut.b1 < 8'd2)) ||
      ((idx == 3'd2) && (cmd == 8'h11) && (\dut.b1 < 8'd16)) ||
      ((idx == 3'd2) && ((cmd == 8'h06) || (cmd == 8'h0F)) && (\dut.b1 < 8'd2) &&
       !(\dut.b1 [0] ? tx_full1 : tx_full0)) ||
      ((idx == 3'd1) && (cmd == 8'h07) && (cur < 8'd2) &&
       !(cur[0] ? rx_empty1 : rx_empty0)) ||
      ((idx == 3'd1) && ((cmd == 8'h08) || (cmd == 8'h09))) ||
      ((idx == 3'd6) && (cmd == 8'h0C) && (\dut.b1 < 8'd2) && (\dut.b2 < 8'd4)) ||
      ((idx == 3'd2) && (cmd == 8'h0D) && (\dut.b1 < 8'd2)));

  // Or the host clocks the first bit of a burst byte out.
  wire       takes  = \dut.burst_live && edge_in && (bits == 3'd0);
  wire       b_lane = \dut.b1 [0];
  wire       front_empty = b_lane ? rx_empty1 : rx_empty0;
  wire [7:0] front       = b_lane ? rx_data1 : rx_data0;

  // The first clock is a reset clock.
  reg live;
  initial live = 1'b0;
  always @(*) if (!live) assume (!rst_n);
  // During a burst command a queue keeps its front byte until it is popped. Only BUF_CFG can
  // clear a queue, and it cannot run inside a burst.
  always @(posedge clk) if (live && $past(rst_n)) begin
    if ($past((cmd == 8'h10) && !rx_empty0 && !(rx_pop && !rx_lane)))
      assume (!rx_empty0 && (rx_data0 == $past(rx_data0)));
    if ($past((cmd == 8'h10) && !rx_empty1 && !(rx_pop && rx_lane)))
      assume (!rx_empty1 && (rx_data1 == $past(rx_data1)));
  end
  always @(posedge clk) begin
    live <= 1'b1;
    if (live) begin
      assert (\dut.sck_d == sck_q);
      assert (\dut.bit_cnt == bits);
      assert (\dut.rx_shift == shift);
      if (\dut.byte_stb ) assert ((bits == 3'd0) && sck_q && !\dut.cs_d && (cur == shift));
      if ($past(!rst_n)) begin
        assert (!sticky_fault && (strobes == 4'd0));
      end else begin
        assert (\dut.byte_stb == $past(edge_in && (bits == 3'd7)));
        assert (strobes <= 4'd1);
        assert ((strobes != 4'd0) == $past(fires || takes));
        // Chip select high in the decode cycle suppresses everything.
        if ($past(cs_n)) assert (strobes == 4'd0);
        // Faults are sticky and an unknown opcode always raises one.
        if ($past(sticky_fault)) assert (sticky_fault);
        if ($past(byte_ok && (idx == 3'd0) && (cur > 8'h14))) assert (sticky_fault);
        if (imem_we == 2'b11) begin
          assert (imem_addr == $past(\dut.b1 ));
          assert (imem_wdata == {$past(\dut.b2 ), $past(cur)});
        end else if (imem_we != 2'd0) begin
          assert (imem_we == ($past(\dut.b1 [0]) ? 2'b10 : 2'b01));
          assert (imem_addr == $past(\dut.b2 ));
        end
        // A program word is on its way only right after the byte that asked for it.
        if (\dut.rd_imem_wait != 2'd0) begin
          assert (({1'b0, bits} + {2'b0, \dut.rd_imem_wait } <= 4'd2) && !\dut.byte_stb );
          assert (((cmd == 8'h03) && (idx == 3'd2)) || ((cmd == 8'h14) && (idx == 3'd3)));
        end
        if (\dut.rd_imem_wait == 2'd2) assert (!\dut.cs_d );
        // A burst removes the very byte it is sending, and never from an empty queue.
        if (\dut.burst_live ) begin
          assert ((cmd == 8'h10) && (\dut.b1 < 8'd2) && (idx == 3'd2));
          assert (!rx_pop && !front_empty && (\dut.resp == front));
        end
        if (rx_pop) assert (!\dut.byte_stb );
        if ((cmd == 8'h0F) || (cmd == 8'h10)) assert (idx <= 3'd2);
        if ($past(takes)) begin
          assert (rx_pop && (rx_lane == $past(b_lane)));
        end
        assert (tx_flush == $past(cs_n && !\dut.cs_d && ((cmd == 8'h06) || (cmd == 8'h0F))));
        if (buf_cfg_we) begin
          assert ((buf_ctrl == $past(\dut.b1 [3:0])) && (buf_start == $past(cur)));
        end
        if (tx_push) assert ((tx_data == $past(cur)) && (tx_lane == $past(\dut.b1 [0])));
      end
    end
  end
endmodule
