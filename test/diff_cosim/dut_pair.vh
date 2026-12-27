// The two chips under comparison and an exact check of their state. The bench
// supplies clk, rst_n, ena, ui_in, uio_in, h_uo_cmp, and task fail_sig.
  wire [7:0] g_uo, g_uio, g_oe;
  wire [7:0] h_uo, h_uio, h_oe;

  wire [7:0] h_pc0, h_pc1;
  wire [63:0] h_regs0, h_regs1;
  wire [2:0] h_tx0, h_tx1, h_rx0, h_rx1;
  wire [31:0] h_crc0, h_crc1;
  wire [16:0] h_wd0, h_wd1;
  wire [3:0] h_trig, h_tset0, h_tclr0, h_tset1, h_tclr1;
  wire [15:0] h_ins0, h_ins1;
  wire [13:0] h_buf_cfg;
  wire [21:0] h_txb, h_rxb;

  tt_um_matthewk84_dual_pin_cpu gold (
      .ui_in(ui_in), .uo_out(g_uo), .uio_in(uio_in), .uio_out(g_uio),
      .uio_oe(g_oe), .ena(ena), .clk(clk), .rst_n(rst_n)
  );

  hc_tt_um_matthewk84_dual_pin_cpu_dbg hc (
      .ui_in(ui_in), .uo_out(h_uo), .uio_in(uio_in), .uio_out(h_uio),
      .uio_oe(h_oe), .ena(ena), .clk(clk), .rst_n(rst_n),
      .pc0(h_pc0), .pc1(h_pc1), .regs0(h_regs0), .regs1(h_regs1),
      .tx0_lvl(h_tx0), .tx1_lvl(h_tx1), .rx0_lvl(h_rx0), .rx1_lvl(h_rx1),
      .crc0(h_crc0), .crc1(h_crc1), .wd0(h_wd0), .wd1(h_wd1), .trig(h_trig),
      .tset0(h_tset0), .tclr0(h_tclr0), .tset1(h_tset1), .tclr1(h_tclr1),
      .ins0(h_ins0), .ins1(h_ins1), .buf_cfg(h_buf_cfg), .txb(h_txb), .rxb(h_rxb)
  );

  // Packet buffer registers, packed the way both models report them.
  wire [13:0] g_buf_cfg = {gold.u_core.rxb_filled, gold.u_core.buf_clear,
                           gold.u_core.rxb_lane, gold.u_core.rxb_on, gold.u_core.txb_lane,
                           gold.u_core.txb_on, gold.u_core.txb_start};
  wire [21:0] g_txb = {gold.u_core.u_txbuf.open, gold.u_core.u_txbuf.reading,
                       gold.u_core.u_txbuf.out_valid, gold.u_core.u_txbuf.out_data,
                       gold.u_core.u_txbuf.stored};
  wire [21:0] g_rxb = {gold.u_core.u_rxbuf.open, gold.u_core.u_rxbuf.reading,
                       gold.u_core.u_rxbuf.out_valid, gold.u_core.u_rxbuf.out_data,
                       gold.u_core.u_rxbuf.stored};

  task check_eq;
    input [255:0] name;
    input [63:0] expv;
    input [63:0] actv;
    begin
      if (expv !== actv) fail_sig(name, expv, actv);
    end
  endtask

  task compare_state;
    begin
      check_eq("uo_out", g_uo, h_uo_cmp);
      check_eq("uio_out", g_uio, h_uio);
      check_eq("uio_oe", g_oe, h_oe);
      check_eq("pc0", gold.u_core.u_lane0.pc, h_pc0);
      check_eq("pc1", gold.u_core.u_lane1.pc, h_pc1);
      check_eq("regs0", {gold.u_core.u_lane0.u_rf.r7, gold.u_core.u_lane0.u_rf.r6,
                         gold.u_core.u_lane0.u_rf.r5, gold.u_core.u_lane0.u_rf.r4,
                         gold.u_core.u_lane0.u_rf.r3, gold.u_core.u_lane0.u_rf.r2,
                         gold.u_core.u_lane0.u_rf.r1, gold.u_core.u_lane0.u_rf.r0}, h_regs0);
      check_eq("regs1", {gold.u_core.u_lane1.u_rf.r7, gold.u_core.u_lane1.u_rf.r6,
                         gold.u_core.u_lane1.u_rf.r5, gold.u_core.u_lane1.u_rf.r4,
                         gold.u_core.u_lane1.u_rf.r3, gold.u_core.u_lane1.u_rf.r2,
                         gold.u_core.u_lane1.u_rf.r1, gold.u_core.u_lane1.u_rf.r0}, h_regs1);
      check_eq("tx0_lvl", gold.u_core.u_tx0.level, h_tx0);
      check_eq("tx1_lvl", gold.u_core.u_tx1.level, h_tx1);
      check_eq("rx0_lvl", gold.u_core.u_rx0.level, h_rx0);
      check_eq("rx1_lvl", gold.u_core.u_rx1.level, h_rx1);
      check_eq("crc0", gold.u_core.u_lane0.u_crc.crc, h_crc0);
      check_eq("crc1", gold.u_core.u_lane1.u_crc.crc, h_crc1);
      check_eq("wd0", gold.u_core.u_lane0.u_wd.count, h_wd0);
      check_eq("wd1", gold.u_core.u_lane1.u_wd.count, h_wd1);
      check_eq("trig", gold.u_core.u_trig.trig, h_trig);
      check_eq("tset0", gold.u_core.u_lane0.trig_set, h_tset0);
      check_eq("tclr0", gold.u_core.u_lane0.trig_clr, h_tclr0);
      check_eq("tset1", gold.u_core.u_lane1.trig_set, h_tset1);
      check_eq("buf_cfg", g_buf_cfg, h_buf_cfg);
      check_eq("txb", g_txb, h_txb);
      check_eq("rxb", g_rxb, h_rxb);
      check_eq("tclr1", gold.u_core.u_lane1.trig_clr, h_tclr1);
    end
  endtask
