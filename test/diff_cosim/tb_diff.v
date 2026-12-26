`timescale 1ns / 1ps
// Dual-DUT cycle compare: Power-of-Ten src/ vs Hardcaml-emitted top.
`default_nettype none

module tb_diff;
  reg clk;
  reg rst_n;
  reg ena;
  reg [7:0] ui_in;
  reg [7:0] uio_in;

  wire [7:0] g_uo, g_uio, g_oe;
  wire [7:0] h_uo, h_uio, h_oe;
  wire [7:0] h_uo_cmp;

  wire [7:0] h_pc0, h_pc1;
  wire [63:0] h_regs0, h_regs1;
  wire [2:0] h_tx0, h_tx1, h_rx0, h_rx1;
  wire [31:0] h_crc0, h_crc1;
  wire [16:0] h_wd0, h_wd1;
  wire [3:0] h_trig, h_tset0, h_tclr0, h_tset1, h_tclr1;
  wire [15:0] h_ins0, h_ins1;

  integer cycle;
  integer run_cycles;
  integer seed;
  integer inject;
  integer inject_cycle;
  integer mask;
  integer tx0;
  integer crc8;
  integer stim;
  integer spi_mode;
  integer dump_fd;
  integer hex_fd;
  integer i;
  integer k;
  integer pin_i;
  integer run_i;
  integer load_i;
  integer mismatches;
  integer seen;
  integer last_sck;
  integer bit_i;
  integer uart_phase;
  integer uart_left;
  integer idle_sck;
  integer cpha;
  integer sck;
  integer leading;
  integer trailing;
  integer sample_edge;
  integer drive_edge;
  integer bitv;
  integer scl;
  integer sda_rel;
  integer val;
  integer driven;
  integer bit;
  reg [15:0] words [0:255];
  reg [1023:0] hex_path;
  reg [1023:0] dump_path;
  reg [1023:0] prog_name;
  wire [7:0] inj_uo;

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
      .ins0(h_ins0), .ins1(h_ins1)
  );

  assign inj_uo = (inject != 0 && cycle == inject_cycle) ? (h_uo ^ 8'h01) : h_uo;
  assign h_uo_cmp = inj_uo;

  initial clk = 1'b0;
  always #5 clk = ~clk;

  task fail_sig;
    input [255:0] name;
    input [63:0] expv;
    input [63:0] actv;
    begin
      $display("MISMATCH cycle=%0d signal=%0s expected=0x%0h actual=0x%0h instr=0x%04h program=%0s seed=%0d",
               cycle, name, expv, actv, (^gold.u_core.ins0 === 1'bx) ? 16'h0000 : gold.u_core.ins0,
               prog_name, seed);
      mismatches = mismatches + 1;
      $fatal(1);
    end
  endtask

  task check_eq;
    input [255:0] name;
    input [63:0] expv;
    input [63:0] actv;
    begin
      if (expv !== actv) fail_sig(name, expv, actv);
    end
  endtask

  task compare_cycle;
    begin
      cycle = cycle + 1;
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
      check_eq("tclr1", gold.u_core.u_lane1.trig_clr, h_tclr1);
      if (dump_fd != 0) begin
        $fwrite(dump_fd,
                "%0d %02h %02h %02h %02h %02h %02h %02h %04h %04h %016h %016h %0d %0d %0d %0d %08h %08h %05h %05h %0h %0h %0h %0h %0h %02h %02h\n",
                cycle, g_uo, g_uio, g_oe, ui_in, uio_in, gold.u_core.u_lane0.pc,
                gold.u_core.u_lane1.pc, gold.u_core.ins0, gold.u_core.ins1,
                {gold.u_core.u_lane0.u_rf.r7, gold.u_core.u_lane0.u_rf.r6,
                 gold.u_core.u_lane0.u_rf.r5, gold.u_core.u_lane0.u_rf.r4,
                 gold.u_core.u_lane0.u_rf.r3, gold.u_core.u_lane0.u_rf.r2,
                 gold.u_core.u_lane0.u_rf.r1, gold.u_core.u_lane0.u_rf.r0},
                {gold.u_core.u_lane1.u_rf.r7, gold.u_core.u_lane1.u_rf.r6,
                 gold.u_core.u_lane1.u_rf.r5, gold.u_core.u_lane1.u_rf.r4,
                 gold.u_core.u_lane1.u_rf.r3, gold.u_core.u_lane1.u_rf.r2,
                 gold.u_core.u_lane1.u_rf.r1, gold.u_core.u_lane1.u_rf.r0},
                gold.u_core.u_tx0.level, gold.u_core.u_tx1.level,
                gold.u_core.u_rx0.level, gold.u_core.u_rx1.level,
                gold.u_core.u_lane0.u_crc.crc, gold.u_core.u_lane1.u_crc.crc,
                gold.u_core.u_lane0.u_wd.count, gold.u_core.u_lane1.u_wd.count,
                gold.u_core.u_trig.trig, gold.u_core.u_lane0.trig_set,
                gold.u_core.u_lane0.trig_clr, gold.u_core.u_lane1.trig_set,
                gold.u_core.u_lane1.trig_clr, gold.u_core.u_lane0.halted,
                gold.u_core.u_lane1.halted);
      end
    end
  endtask

  task tick;
    begin
      @(posedge clk);
      #1;
      compare_cycle;
      apply_stim;
    end
  endtask

  task settle;
    input integer n;
    integer sk;
    begin
      for (sk = 0; sk < n; sk = sk + 1) tick;
    end
  endtask

  task set_ui_bit;
    input integer b;
    input integer v;
    begin
      if (v != 0) ui_in = ui_in | (8'h1 << b);
      else ui_in = ui_in & ~(8'h1 << b);
    end
  endtask

  task xfer_byte;
    input [7:0] mosi_byte;
    integer bi;
    begin
      for (bi = 0; bi < 8; bi = bi + 1) begin
        set_ui_bit(2, (mosi_byte >> (7 - bi)) & 1);
        settle(6);
        set_ui_bit(0, 1);
        settle(6);
        set_ui_bit(0, 0);
        settle(6);
      end
    end
  endtask

  task host_begin;
    begin
      set_ui_bit(1, 0);
      settle(8);
    end
  endtask

  task host_end;
    begin
      set_ui_bit(0, 0);
      set_ui_bit(1, 1);
      settle(8);
    end
  endtask

  task host_cmd1;
    input [7:0] op;
    begin
      host_begin;
      xfer_byte(op);
      host_end;
    end
  endtask

  task host_cmd2;
    input [7:0] op;
    input [7:0] a;
    begin
      host_begin;
      xfer_byte(op);
      xfer_byte(a);
      host_end;
    end
  endtask

  task host_wr_imem;
    input [7:0] addr;
    input [15:0] word;
    begin
      host_begin;
      xfer_byte(8'h02);
      xfer_byte(addr);
      xfer_byte(word[15:8]);
      xfer_byte(word[7:0]);
      host_end;
    end
  endtask

  task host_tx_push;
    input [7:0] lane;
    input [7:0] data;
    begin
      host_begin;
      xfer_byte(8'h06);
      xfer_byte(lane);
      xfer_byte(data);
      host_end;
    end
  endtask

  task host_wr_crc8;
    input [7:0] lane;
    begin
      host_begin;
      xfer_byte(8'h0C);
      xfer_byte(lane);
      xfer_byte(8'h03);
      xfer_byte(8'h00);
      xfer_byte(8'h00);
      xfer_byte(8'h00);
      xfer_byte(8'h08);
      host_end;
    end
  endtask

  task apply_stim;
    begin
      if (stim == 1) begin
        // UART RX bitstream is applied from the run loop.
      end else if (stim == 2) begin
        idle_sck = (spi_mode >= 2) ? 1 : 0;
        cpha = spi_mode & 1;
        sck = ((g_oe & 8'h01) && (g_uio & 8'h01)) ? 1 : 0;
        leading = (sck != last_sck) && (((spi_mode < 2) && (sck == 1)) || ((spi_mode >= 2) && (sck == 0)));
        trailing = (sck != last_sck) && !leading;
        sample_edge = cpha ? trailing : leading;
        drive_edge = cpha ? leading : ((seen == 0) && (g_oe & 8'h08) && !(g_uio & 8'h08));
        if (drive_edge || ((cpha == 0) && (seen == 0) && (g_oe & 8'h08) && !(g_uio & 8'h08) && (sck == last_sck))) begin
          bitv = (seen < 8) ? ((8'h5A >> (7 - seen)) & 1) : 0;
          if (bitv) uio_in = uio_in | 8'h04;
          else uio_in = uio_in & ~8'h04;
        end
        if (sample_edge && seen < 8) begin
          seen = seen + 1;
          bitv = (seen < 8) ? ((8'h5A >> (7 - seen)) & 1) : 0;
          if (bitv) uio_in = uio_in | 8'h04;
          else uio_in = uio_in & ~8'h04;
        end
        last_sck = sck;
      end else if (stim == 3) begin
        val = 0;
        for (pin_i = 0; pin_i < 2; pin_i = pin_i + 1) begin
          driven = (g_oe >> pin_i) & 1;
          bit = driven ? ((g_uio >> pin_i) & 1) : 1;
          val = val | (bit << pin_i);
        end
        scl = val & 1;
        sda_rel = ((g_oe >> 1) & 1) == 0;
        if (scl && sda_rel) val = val & ~8'h02;
        uio_in = val[7:0];
      end else if (stim == 4) begin
        bitv = ((g_oe & 1) && (g_uio & 1)) ? 1 : 0;
        if (!(g_oe & 1)) bitv = 1;
        if (bitv) uio_in = uio_in | 8'h10;
        else uio_in = uio_in & ~8'h10;
      end
    end
  endtask

  task load_hex;
    begin
      hex_fd = $fopen(hex_path, "r");
      if (hex_fd == 0) begin
        $display("cannot open hex %0s", hex_path);
        $fatal(1);
      end
      for (load_i = 0; load_i < 256; load_i = load_i + 1) words[load_i] = 16'h0000;
      load_i = 0;
      while (!$feof(hex_fd) && load_i < 256) begin
        if ($fscanf(hex_fd, "%h", words[load_i]) == 1) load_i = load_i + 1;
      end
      $fclose(hex_fd);
    end
  endtask

  initial begin
    cycle = 0;
    mismatches = 0;
    run_cycles = 800;
    seed = 1;
    inject = 0;
    inject_cycle = 40;
    mask = 1;
    tx0 = -1;
    crc8 = 0;
    stim = 0;
    spi_mode = 0;
    dump_fd = 0;
    seen = 0;
    last_sck = 0;
    uart_phase = 0;
    uart_left = 0;
    ena = 1'b1;
    ui_in = 8'h02;
    uio_in = 8'h00;
    rst_n = 1'b0;
    prog_name = "unknown";
    hex_path = "program.hex";
    dump_path = "";
    if (!$value$plusargs("PROG=%s", prog_name)) prog_name = "unknown";
    if (!$value$plusargs("HEX=%s", hex_path)) hex_path = "program.hex";
    if (!$value$plusargs("DUMP=%s", dump_path)) dump_path = "";
    if (!$value$plusargs("RUN=%d", run_cycles)) run_cycles = 800;
    if (!$value$plusargs("SEED=%d", seed)) seed = 1;
    if (!$value$plusargs("INJECT=%d", inject)) inject = 0;
    if (!$value$plusargs("INJECT_CYCLE=%d", inject_cycle)) inject_cycle = 40;
    if (!$value$plusargs("MASK=%d", mask)) mask = 1;
    if (!$value$plusargs("TX0=%d", tx0)) tx0 = -1;
    if (!$value$plusargs("CRC8=%d", crc8)) crc8 = 0;
    if (!$value$plusargs("STIM=%d", stim)) stim = 0;
    if (!$value$plusargs("SPIMODE=%d", spi_mode)) spi_mode = 0;
    if (dump_path != "") dump_fd = $fopen(dump_path, "w");
    load_hex;
    settle(8);
    rst_n = 1'b1;
    settle(8);
    if (stim == 1) uio_in = 8'h02;
    if (stim == 3) uio_in = 8'h03;
    if (stim == 5) uio_in = 8'h01;
    set_ui_bit(3, 0);
    settle(8);
    for (load_i = 0; load_i < 256; load_i = load_i + 1) host_wr_imem(load_i[7:0], words[load_i]);
    host_cmd1(8'h0A);
    if (crc8 != 0) begin
      host_wr_crc8(8'h00);
      host_wr_crc8(8'h01);
    end
    if (tx0 >= 0) host_tx_push(8'h00, tx0[7:0]);
    host_cmd2(8'h08, mask[7:0]);
    set_ui_bit(3, 1);
    settle(8);
    if (stim == 5) begin
      settle(16);
      set_ui_bit(5, 1);
    end
    uart_phase = 0;
    uart_left = 12;
    for (run_i = 0; run_i < run_cycles; run_i = run_i + 1) begin
      tick;
      if (stim == 1) begin
        if (uart_left > 0) uart_left = uart_left - 1;
        else begin
          if (uart_phase == 0) begin
            uio_in = 8'h00;
            uart_left = 15;
            uart_phase = 1;
            bit_i = 0;
          end else if (uart_phase == 1) begin
            bitv = (8'h3C >> bit_i) & 1;
            if (bitv) uio_in = 8'h02;
            else uio_in = 8'h00;
            uart_left = 15;
            bit_i = bit_i + 1;
            if (bit_i == 8) uart_phase = 2;
          end else if (uart_phase == 2) begin
            uio_in = 8'h02;
            uart_phase = 3;
          end
        end
      end
      if (stim == 5 && run_i == 40) set_ui_bit(5, 0);
    end
    if (dump_fd != 0) $fclose(dump_fd);
    $display("PASS program=%0s cycles=%0d seed=%0d", prog_name, cycle, seed);
    $finish;
  end
endmodule
