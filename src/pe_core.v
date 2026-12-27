`timescale 1ns / 1ps
// Dual-lane core: shared IMEM, host loader, trigger bus, FIFOs, cycle counter.
`default_nettype none

module pe_core (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       ena,
    input  wire [7:0] ui_sync,
    input  wire [7:0] uio_sync,
    output wire [7:0] uo_out,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe
);
  wire core_rst_n = rst_n && ena;

  wire        imem_we;
  wire [7:0]  imem_addr;
  wire [15:0] imem_wdata;
  wire [15:0] imem_rdata_h;
  wire [7:0]  pc0, pc1, npc0, npc1;
  wire [15:0] ins0, ins1;

  wire        cfg_we, cfg_lane;
  wire [2:0]  cfg_idx;
  wire [7:0]  cfg_data;
  wire        tx_push, tx_lane;
  wire [7:0]  tx_data;
  wire        rx_pop, rx_lane;
  wire        start_pulse, halt_pulse, eng_rst_pulse;
  wire [1:0]  lane_mask;
  wire        crc_we, crc_lane;
  wire [1:0]  crc_field;
  wire [31:0] crc_word;
  wire        edge_we, edge_lane;
  wire [7:0]  edge_cfg_w;
  wire        host_miso, host_ready, host_fault;

  wire        tx0_empty, tx0_full, tx1_empty, tx1_full;
  wire        rx0_empty, rx0_full, rx1_empty, rx1_full;
  wire [7:0]  tx0_rdata, tx1_rdata, rx0_rdata, rx1_rdata;
  wire [2:0]  tx0_lvl, tx1_lvl, rx0_lvl, rx1_lvl;
  wire        tx0_pop, tx1_pop, rx0_push, rx1_push;
  wire [7:0]  rx0_wdata, rx1_wdata;

  wire [3:0]  pin_out0, pin_oe0, pin_out1, pin_oe1;
  wire        halt0, halt1, fault0, fault1, tmo0, tmo1;
  wire [15:0] ts0, ts1;
  wire [3:0]  tset0, tclr0, tset1, tclr1, trig;
  wire        any_trig;
  wire        cutthru0, cutthru1, fifo_stall0, fifo_stall1;
  wire [15:0] lat_last, lat_min, lat_max, lat_frames, lat_stalls;
  wire        lat_busy, lat_jitter;
  reg  [1:0]  trig_d;
  wire        lat_start = trig[0] && !trig_d[0];
  wire        lat_stop  = trig[1] && !trig_d[1];

  reg         run_s;
  reg         step_d;
  reg         step_d2;
  // HOST_STEP opens a two-cycle window: one cycle to fetch, one to execute.
  wire        step_win = (ui_sync[4] && !step_d) || (step_d && !step_d2);
  wire        run_en = ui_sync[3] || step_win;

  reg [15:0] cycle_cnt;
  reg [31:0] crc_poly0, crc_init0, crc_xor0;
  reg [31:0] crc_poly1, crc_init1, crc_xor1;
  reg [5:0]  crc_w0, crc_w1;
  reg        crc_refin0, crc_refout0, crc_refin1, crc_refout1;
  reg [7:0]  edge0, edge1;

  wire host_tx_push0 = tx_push && !tx_lane;
  wire host_tx_push1 = tx_push &&  tx_lane;
  wire host_rx_pop0  = rx_pop && !rx_lane;
  wire host_rx_pop1  = rx_pop &&  rx_lane;

  always @(posedge clk) begin
    if (!core_rst_n) begin
      run_s     <= 1'b0;
      step_d    <= 1'b0;
      step_d2   <= 1'b0;
      cycle_cnt <= 16'd0;
      trig_d    <= 2'd0;
    end else begin
      run_s     <= ui_sync[3];
      step_d    <= ui_sync[4];
      step_d2   <= step_d;
      cycle_cnt <= cycle_cnt + 16'd1;
      trig_d    <= trig[1:0];
    end
  end

  always @(posedge clk) begin
    if (!core_rst_n) begin
      crc_poly0   <= 32'h0000_8005;
      crc_init0   <= 32'h0000_FFFF;
      crc_xor0    <= 32'd0;
      crc_w0      <= 6'd16;
      crc_refin0  <= 1'b0;
      crc_refout0 <= 1'b0;
      crc_poly1   <= 32'h0000_8005;
      crc_init1   <= 32'h0000_FFFF;
      crc_xor1    <= 32'd0;
      crc_w1      <= 6'd16;
      crc_refin1  <= 1'b0;
      crc_refout1 <= 1'b0;
      edge0       <= 8'd0;
      edge1       <= 8'd0;
    end else begin
      if (crc_we && !crc_lane) begin
        case (crc_field)
          2'd0: crc_poly0 <= crc_word;
          2'd1: crc_init0 <= crc_word;
          2'd2: crc_xor0  <= crc_word;
          default: begin
            crc_w0      <= crc_word[5:0];
            crc_refin0  <= crc_word[6];
            crc_refout0 <= crc_word[7];
          end
        endcase
      end
      if (crc_we && crc_lane) begin
        case (crc_field)
          2'd0: crc_poly1 <= crc_word;
          2'd1: crc_init1 <= crc_word;
          2'd2: crc_xor1  <= crc_word;
          default: begin
            crc_w1      <= crc_word[5:0];
            crc_refin1  <= crc_word[6];
            crc_refout1 <= crc_word[7];
          end
        endcase
      end
      if (edge_we && !edge_lane) edge0 <= edge_cfg_w;
      if (edge_we &&  edge_lane) edge1 <= edge_cfg_w;
    end
  end

  wire host_sel = !run_en;
  reg  fetch_valid;
  always @(posedge clk) begin
    if (!core_rst_n || host_sel) begin
      fetch_valid <= 1'b0;
    end else begin
      fetch_valid <= 1'b1;
    end
  end

  pe_imem u_imem (
      .clk(clk), .rst_n(core_rst_n), .host_sel(host_sel),
      .we(imem_we), .waddr(imem_addr),
      .wdata(imem_wdata), .raddr0(npc0), .raddr1(npc1), .raddr_h(imem_addr),
      .rdata0(ins0), .rdata1(ins1), .rdata_h(imem_rdata_h)
  );

  pe_fifo u_tx0 (
      .clk(clk), .rst_n(core_rst_n), .push(host_tx_push0), .pop(tx0_pop),
      .din(tx_data), .dout(tx0_rdata), .empty(tx0_empty), .full(tx0_full),
      .level(tx0_lvl)
  );
  pe_fifo u_tx1 (
      .clk(clk), .rst_n(core_rst_n), .push(host_tx_push1), .pop(tx1_pop),
      .din(tx_data), .dout(tx1_rdata), .empty(tx1_empty), .full(tx1_full),
      .level(tx1_lvl)
  );
  pe_fifo u_rx0 (
      .clk(clk), .rst_n(core_rst_n), .push(rx0_push), .pop(host_rx_pop0),
      .din(rx0_wdata), .dout(rx0_rdata), .empty(rx0_empty), .full(rx0_full),
      .level(rx0_lvl)
  );
  pe_fifo u_rx1 (
      .clk(clk), .rst_n(core_rst_n), .push(rx1_push), .pop(host_rx_pop1),
      .din(rx1_wdata), .dout(rx1_rdata), .empty(rx1_empty), .full(rx1_full),
      .level(rx1_lvl)
  );

  pe_trig u_trig (
      .clk(clk), .rst_n(core_rst_n),
      .set0(tset0), .clr0(tclr0), .set1(tset1), .clr1(tclr1),
      .ext_trig(ui_sync[5]), .trig(trig), .any_trig(any_trig)
  );

  pe_latmon u_latmon (
      .clk(clk), .rst_n(core_rst_n),
      .start(lat_start), .stop(lat_stop),
      .fifo_stall(fifo_stall0 || fifo_stall1),
      .last(lat_last), .min_lat(lat_min), .max_lat(lat_max),
      .frames(lat_frames), .stall_cycles(lat_stalls),
      .busy(lat_busy), .jitter(lat_jitter)
  );

  pe_lane #(.RESET_PC(8'd0)) u_lane0 (
      .clk(clk), .rst_n(core_rst_n), .run_en(run_en && fetch_valid),
      .start(start_pulse && lane_mask[0]),
      .halt_req(halt_pulse && lane_mask[0]),
      .eng_reset(eng_rst_pulse),
      .instr(ins0), .pc(pc0), .npc(npc0),
      .pin_in(uio_sync[3:0]), .pin_out(pin_out0), .pin_oe(pin_oe0),
      .tx_empty(tx0_empty), .tx_full(tx0_full), .tx_rdata(tx0_rdata), .tx_pop(tx0_pop),
      .rx_empty(rx0_empty), .rx_full(rx0_full), .rx_push(rx0_push), .rx_wdata(rx0_wdata),
      .tx_level(tx0_lvl), .rx_level(rx0_lvl),
      .trig_in(trig), .trig_set(tset0), .trig_clr(tclr0),
      .cycle_cnt(cycle_cnt),
      .crc_poly(crc_poly0), .crc_init(crc_init0), .crc_xor(crc_xor0),
      .crc_width(crc_w0), .crc_refin(crc_refin0), .crc_refout(crc_refout0),
      .edge_cfg(edge0),
      .cfg_we(cfg_we && !cfg_lane), .cfg_idx(cfg_idx), .cfg_data(cfg_data),
      .halted(halt0), .fault(fault0), .tmo_flag(tmo0), .ts_cap(ts0),
      .cutthru(cutthru0), .fifo_stall(fifo_stall0)
  );

  pe_lane #(.RESET_PC(8'd128)) u_lane1 (
      .clk(clk), .rst_n(core_rst_n), .run_en(run_en && fetch_valid),
      .start(start_pulse && lane_mask[1]),
      .halt_req(halt_pulse && lane_mask[1]),
      .eng_reset(eng_rst_pulse),
      .instr(ins1), .pc(pc1), .npc(npc1),
      .pin_in(uio_sync[7:4]), .pin_out(pin_out1), .pin_oe(pin_oe1),
      .tx_empty(tx1_empty), .tx_full(tx1_full), .tx_rdata(tx1_rdata), .tx_pop(tx1_pop),
      .rx_empty(rx1_empty), .rx_full(rx1_full), .rx_push(rx1_push), .rx_wdata(rx1_wdata),
      .tx_level(tx1_lvl), .rx_level(rx1_lvl),
      .trig_in(trig), .trig_set(tset1), .trig_clr(tclr1),
      .cycle_cnt(cycle_cnt),
      .crc_poly(crc_poly1), .crc_init(crc_init1), .crc_xor(crc_xor1),
      .crc_width(crc_w1), .crc_refin(crc_refin1), .crc_refout(crc_refout1),
      .edge_cfg(edge1),
      .cfg_we(cfg_we && cfg_lane), .cfg_idx(cfg_idx), .cfg_data(cfg_data),
      .halted(halt1), .fault(fault1), .tmo_flag(tmo1), .ts_cap(ts1),
      .cutthru(cutthru1), .fifo_stall(fifo_stall1)
  );

  wire [7:0] status_byte = {tmo1, tmo0, host_fault | fault0 | fault1,
                            !rx1_empty, !rx0_empty, halt1, halt0, host_ready};
  wire [7:0] fault_byte = {4'd0, fault1, fault0, host_fault, 1'b0};

  host_loader u_host (
      .clk(clk), .rst_n(core_rst_n),
      .sck(ui_sync[0]), .cs_n(ui_sync[1]), .mosi(ui_sync[2]),
      .miso(host_miso), .ready(host_ready),
      .imem_we(imem_we), .imem_addr(imem_addr), .imem_wdata(imem_wdata),
      .imem_rdata(imem_rdata_h),
      .cfg_we(cfg_we), .cfg_lane(cfg_lane), .cfg_idx(cfg_idx), .cfg_data(cfg_data),
      .tx_push(tx_push), .tx_lane(tx_lane), .tx_data(tx_data),
      .tx_full0(tx0_full), .tx_full1(tx1_full),
      .rx_pop(rx_pop), .rx_lane(rx_lane),
      .rx_data0(rx0_rdata), .rx_data1(rx1_rdata),
      .rx_empty0(rx0_empty), .rx_empty1(rx1_empty),
      .start_pulse(start_pulse), .halt_pulse(halt_pulse),
      .eng_rst_pulse(eng_rst_pulse), .lane_mask(lane_mask),
      .crc_we(crc_we), .crc_lane(crc_lane), .crc_field(crc_field), .crc_word(crc_word),
      .edge_we(edge_we), .edge_lane(edge_lane), .edge_cfg(edge_cfg_w),
      .status_byte(status_byte), .fault_byte(fault_byte),
      .ts0(ts0), .ts1(ts1), .sticky_fault(host_fault)
  );

  assign uo_out  = ena ? {cycle_cnt[8], any_trig, !rx1_empty, !rx0_empty,
                          halt1, halt0, host_ready, host_miso} : 8'd0;
  assign uio_out = ena ? {pin_out1, pin_out0} : 8'd0;
  assign uio_oe  = ena ? {pin_oe1, pin_oe0} : 8'd0;

`ifdef FORMAL
  always @(posedge clk) begin
    if (!ena) begin
      assert (uio_oe == 8'd0);
    end
    if (core_rst_n) begin
      assert (tx0_lvl <= 3'd4);
      if (cutthru0) begin
        assert (fifo_stall0 == 1'b0);
      end
      if (cutthru1) begin
        assert (fifo_stall1 == 1'b0);
      end
      if (lat_frames >= 16'd1) begin
        assert (lat_min <= lat_max);
      end
    end
  end
`endif

  wire _unused = &{run_s, ui_sync[7:6], pc0, pc1, lat_last, lat_min, lat_max,
                   lat_frames, lat_busy, lat_jitter, lat_stalls, cutthru0,
                   cutthru1, 1'b0};
endmodule
