// Lane control: every stall is bounded by the watchdog, the prefetch address is
// always the next PC, a halted lane is inert, and pins move only on execution.
`default_nettype none
module lane_props (
    input wire clk, input wire rst_n, input wire run_en, input wire start,
    input wire halt_req, input wire eng_reset, input wire [15:0] instr,
    input wire [3:0] pin_in, input wire tx_empty, input wire tx_full,
    input wire [7:0] tx_rdata, input wire rx_empty, input wire rx_full,
    input wire [2:0] tx_level, input wire [2:0] rx_level, input wire [3:0] trig_in,
    input wire [15:0] cycle_cnt, input wire cfg_we, input wire [2:0] cfg_idx,
    input wire [7:0] cfg_data
);
  wire [7:0]  pc, npc, rx_wdata;
  wire [3:0]  pin_out, pin_oe, trig_set, trig_clr;
  wire        tx_pop, rx_push, halted, fault, tmo_flag, cutthru, fifo_stall;
  wire [15:0] ts_cap;
  pe_lane dut (
      .clk(clk), .rst_n(rst_n), .run_en(run_en), .start(start), .halt_req(halt_req),
      .eng_reset(eng_reset), .instr(instr), .pc(pc), .npc(npc), .pin_in(pin_in),
      .pin_out(pin_out), .pin_oe(pin_oe), .tx_empty(tx_empty), .tx_full(tx_full),
      .tx_rdata(tx_rdata), .tx_pop(tx_pop), .rx_empty(rx_empty), .rx_full(rx_full),
      .rx_push(rx_push), .rx_wdata(rx_wdata), .tx_level(tx_level),
      .rx_level(rx_level), .trig_in(trig_in), .trig_set(trig_set),
      .trig_clr(trig_clr), .cycle_cnt(cycle_cnt), .crc_poly(32'h0000_8005),
      .crc_init(32'h0000_FFFF), .crc_xor(32'd0), .crc_width(6'd16),
      .crc_refin(1'b0), .crc_refout(1'b0), .edge_cfg(8'd0), .cfg_we(cfg_we),
      .cfg_idx(cfg_idx), .cfg_data(cfg_data), .halted(halted), .fault(fault),
      .tmo_flag(tmo_flag), .ts_cap(ts_cap), .cutthru(cutthru),
      .fifo_stall(fifo_stall));

  localparam [2:0] ST_EXEC = 3'd1, ST_DELAY = 3'd2, ST_SYNC = 3'd6;
  (* hierconn *) wire [2:0]  \dut.state ;
  (* hierconn *) wire [15:0] \dut.delay_cnt ;
  (* hierconn *) wire [16:0] \dut.u_wd.count ;
  (* hierconn *) wire        \dut.u_wd.armed ;
  wire [2:0]  state = \dut.state ;
  wire [16:0] left  = \dut.u_wd.count ;
  wire        stall = (state > ST_DELAY) && (state <= ST_SYNC);
  wire        go    = rst_n && !eng_reset && run_en && !start && !halt_req && !halted;
  // Opcodes past GET, or DELAY with register select 3, are illegal.
  wire        bad   = (instr[15:11] > 5'h13) ||
                      ((instr[15:11] == 5'h06) && !instr[10] && (instr[9:8] == 2'd3));
  // SET, OUT, OE, and DELAY with side-set are the only pin writers.
  wire        pins  = (instr[15:11] == 5'h01) || (instr[15:11] == 5'h02) ||
                      (instr[15:11] == 5'h03) || (instr[15:11] == 5'h06);

  // The first clock is a reset clock.
  reg live;
  initial live = 1'b0;
  always @(*) if (!live) assume (!rst_n);
  always @(posedge clk) begin
    live <= 1'b1;
    if (live) begin
      // Bounded stalls: always armed, always counting down, leaves at zero.
      assert (left <= 17'd65536);
      if (stall) assert (\dut.u_wd.armed );
      if ($past(stall && go) && stall) assert (left == $past(left) - 17'd1);
      if ($past(stall && go && (left == 17'd0))) assert (state == ST_EXEC);
      if ($past(state == ST_DELAY && go) && (state == ST_DELAY))
        assert (\dut.delay_cnt == $past(\dut.delay_cnt ) - 16'd1);
      // The address sent to the SRAM is the PC of the next clock.
      if ($past(rst_n && !eng_reset)) assert (pc == $past(npc));
      // Reset and engine reset.
      if ($past(!rst_n || eng_reset)) begin
        assert (halted && !fault && !cutthru && (pin_oe == 4'd0) && (pin_out == 4'd0));
        assert (pc == 8'd0);
      end else begin
        if ($past(!go)) assert ((pin_out == $past(pin_out)) && (pin_oe == $past(pin_oe)));
        if ($past((state != ST_EXEC) || !pins))
          assert ((pin_out == $past(pin_out)) && (pin_oe == $past(pin_oe)));
        if ($past(go && (state == ST_EXEC) && bad)) assert (halted && fault);
        if (fault && !$past(fault)) assert ($past(go && (state == ST_EXEC) && bad));
      end
      // No side effects while halted, paused, or on an illegal word.
      if (!go || ((state == ST_EXEC) && bad)) assert (!tx_pop && !rx_push);
      if (tx_pop) assert (!tx_empty);
      if (rx_push) assert (!rx_full);
      if ($past(!go)) assert ((trig_set == 4'd0) && (trig_clr == 4'd0));
    end
  end
endmodule
