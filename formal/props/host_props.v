// Host loader: one command does one thing, illegal traffic does nothing, and the
// SPI frame shape decides when each strobe may fire.
`default_nettype none
module host_props (
    input wire clk, input wire rst_n, input wire sck, input wire cs_n, input wire mosi,
    input wire [15:0] imem_rdata, input wire tx_full0, input wire tx_full1,
    input wire [7:0] rx_data0, input wire [7:0] rx_data1, input wire rx_empty0,
    input wire rx_empty1, input wire [7:0] status_byte, input wire [7:0] fault_byte,
    input wire [15:0] ts0, input wire [15:0] ts1
);
  wire miso, ready, imem_we, cfg_we, cfg_lane, tx_push, tx_lane, rx_pop, rx_lane;
  wire start_pulse, halt_pulse, eng_rst_pulse, crc_we, crc_lane, edge_we, edge_lane;
  wire sticky_fault;
  wire [7:0]  imem_addr, cfg_data, tx_data, edge_cfg;
  wire [15:0] imem_wdata;
  wire [2:0]  cfg_idx;
  wire [1:0]  lane_mask, crc_field;
  wire [31:0] crc_word;
  host_loader dut (
      .clk(clk), .rst_n(rst_n), .sck(sck), .cs_n(cs_n), .mosi(mosi), .miso(miso),
      .ready(ready), .imem_we(imem_we), .imem_addr(imem_addr),
      .imem_wdata(imem_wdata), .imem_rdata(imem_rdata), .cfg_we(cfg_we),
      .cfg_lane(cfg_lane), .cfg_idx(cfg_idx), .cfg_data(cfg_data),
      .tx_push(tx_push), .tx_lane(tx_lane), .tx_data(tx_data), .tx_full0(tx_full0),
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
  wire       byte_ok = \dut.byte_stb && !cs_n;
  wire [2:0] idx = \dut.byte_idx ;
  wire [7:0] cmd = \dut.cmd ;
  wire [7:0] cur = \dut.byte_in ;
  wire [3:0] strobes = imem_we + cfg_we + tx_push + rx_pop + start_pulse +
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

  // The write commands that end on byte `idx` with these operands.
  wire fires = byte_ok && (
      ((idx == 3'd0) && (cur == 8'h0A)) ||
      ((idx == 3'd3) && (cmd == 8'h02)) ||
      ((idx == 3'd3) && (cmd == 8'h04) && (\dut.b1 < 8'd2) && (\dut.b2 < 8'd8)) ||
      ((idx == 3'd2) && (cmd == 8'h06) && (\dut.b1 < 8'd2) &&
       !(\dut.b1 [0] ? tx_full1 : tx_full0)) ||
      ((idx == 3'd1) && (cmd == 8'h07) && (cur < 8'd2) &&
       !(cur[0] ? rx_empty1 : rx_empty0)) ||
      ((idx == 3'd1) && ((cmd == 8'h08) || (cmd == 8'h09))) ||
      ((idx == 3'd6) && (cmd == 8'h0C) && (\dut.b1 < 8'd2) && (\dut.b2 < 8'd4)) ||
      ((idx == 3'd2) && (cmd == 8'h0D) && (\dut.b1 < 8'd2)));

  // The first clock is a reset clock.
  reg live;
  initial live = 1'b0;
  always @(*) if (!live) assume (!rst_n);
  always @(posedge clk) begin
    live <= 1'b1;
    if (live) begin
      assert (\dut.sck_d == sck_q);
      assert (\dut.bit_cnt == bits);
      assert (\dut.rx_shift == shift);
      if (\dut.byte_stb ) assert ((bits == 3'd0) && (cur == shift));
      if ($past(!rst_n)) begin
        assert (!sticky_fault && (strobes == 4'd0));
      end else begin
        assert (\dut.byte_stb == $past(edge_in && (bits == 3'd7)));
        assert (strobes <= 4'd1);
        assert ((strobes != 4'd0) == $past(fires));
        // Chip select high in the decode cycle suppresses everything.
        if ($past(cs_n)) assert (strobes == 4'd0);
        // Faults are sticky and an unknown opcode always raises one.
        if ($past(sticky_fault)) assert (sticky_fault);
        if ($past(byte_ok && (idx == 3'd0) && (cur > 8'h0E))) assert (sticky_fault);
        if (imem_we) begin
          assert (imem_addr == $past(\dut.b1 ));
          assert (imem_wdata == {$past(\dut.b2 ), $past(cur)});
        end
        if (tx_push) assert ((tx_data == $past(cur)) && (tx_lane == $past(\dut.b1 [0])));
      end
    end
  end
endmodule
