`timescale 1ns / 1ps
// Dual-DUT cycle compare: Power-of-Ten src/ vs Hardcaml-emitted top.
`default_nettype none

module tb_diff;
  reg clk;
  reg rst_n;
  reg ena;
  reg [7:0] ui_in;
  reg [7:0] uio_in;

  wire [7:0] h_uo_cmp;
  integer cycle;
  integer run_cycles;
  integer seed;
  integer inject;
  integer inject_cycle;
  integer mask;
  integer tx0;
  integer txn;
  integer tx_i;
  reg [63:0] txw;
  integer crc8;
  integer crc32;      // 1 = CRC-32 for a sender, 2 = for a receiver
  integer bufctl;     // BUF_CFG control bits, or -1 for no packet buffer
  integer bufstart;
  integer txlen;      // frame bytes to send through the TX buffer
  integer rxlen;      // bytes to read back from the RX buffer
  integer wirelen;    // frame bytes played on lane 0 P0
  integer wire_t;
  // Frame guard order: AA D5 4F 07 64 10 27, CRC-8, end mark; bit 0 is sent first.
  wire [65:0] order = {2'b01, 8'hBE, 56'h2710_6407_4FD5AA};
  integer stim;
  integer spi_mode;
  integer trace_fd;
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
  reg [1023:0] trace_path;
  reg [1023:0] prog_name;
  wire [7:0] inj_uo;

  `include "dut_pair.vh"
  `include "core_trace.vh"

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

  task tick;
    begin
      @(posedge clk);
      #1;
      cycle = cycle + 1;
      compare_state;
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

  task host_wr_crc_word;
    input [7:0]  field;
    input [31:0] word;
    begin
      host_begin;
      xfer_byte(8'h0C);
      xfer_byte(8'h00);
      xfer_byte(field);
      xfer_byte(word[31:24]);
      xfer_byte(word[23:16]);
      xfer_byte(word[15:8]);
      xfer_byte(word[7:0]);
      host_end;
    end
  endtask

  function [7:0] frame_byte;
    input integer n;
    frame_byte = n * 167 + (n >> 8);
  endfunction

  // One frame for eth_tx_10m.s in a single burst: length bytes, then the frame.
  task host_tx_frame;
    input integer n;
    integer bn;
    begin
      host_begin;
      xfer_byte(8'h0F);
      xfer_byte(8'h00);
      xfer_byte(n[7:0]);
      xfer_byte((n + 255) >> 8);
      for (bn = 0; bn < n; bn = bn + 1) xfer_byte(frame_byte(bn));
      host_end;
    end
  endtask

  task host_rx_burst;
    input integer n;
    integer bn;
    begin
      host_begin;
      xfer_byte(8'h12);
      xfer_byte(8'h01);
      xfer_byte(8'h00);
      xfer_byte(8'h00);
      host_end;
      host_begin;
      xfer_byte(8'h10);
      xfer_byte(8'h00);
      for (bn = 0; bn < n; bn = bn + 1) xfer_byte(8'h00);
      host_end;
    end
  endtask

  // Manchester level on the wire at clock t: preamble, SFD, then the frame.
  function wire_level;
    input integer t;
    integer nbit;
    reg [7:0] cur;
    begin
      nbit = t / 6;
      cur = (nbit < 56) ? 8'h55 : (nbit < 64) ? 8'hD5 : frame_byte(nbit / 8 - 8);
      wire_level = cur[nbit % 8] ^ ((t % 6) < 3);
    end
  endfunction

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
      end else if (stim == 6) begin
        // Lane 0 pins drive lane 1; lane 1 P3 drives lane 0 P3.
        uio_in = {g_uio[3:0] & g_oe[3:0], g_uio[7] & g_oe[7], 3'b000};
      end else if (stim == 7) begin
        // Every pin reads back what it drives.
        uio_in = g_uio & g_oe;
      end else if (stim == 9) begin
        // Pull-ups on every pin: a pin reads its own level, or 1 when released.
        uio_in = g_uio | ~g_oe;
      end else if (stim == 10) begin
        // CAN: every transmitter can pull the bus low, and both receivers see it.
        uio_in = g_uio | ~g_oe;
        uio_in[1] = uio_in[0] & uio_in[5];
        uio_in[4] = uio_in[1];
      end else if (stim == 11) begin
        // SPI host: chip select high for a while, then a 3.75 MHz clock and changing data.
        uio_in = {4'd0, wire_t[11:9] == 3'd0, 1'b0, wire_t[7], wire_t[3]};
        wire_t = wire_t + 1;
      end else if (stim == 12) begin
        // One guarded order, then idle, over and over: 10 Mbps into both lanes.
        uio_in = ((wire_t % 660) / 6 < 66 && !order[(wire_t % 660) / 6]) ? 8'h00 : 8'h12;
        wire_t = wire_t + 1;
      end else if (stim == 8 && ui_in[3]) begin
        uio_in = {7'd0, (wire_t < 48 * (wirelen + 8)) && wire_level(wire_t)};
        wire_t = wire_t + 1;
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
    txn = 0;
    txw = 64'd0;
    crc8 = 0;
    crc32 = 0;
    bufctl = -1;
    bufstart = 0;
    txlen = 0;
    rxlen = 0;
    wirelen = 0;
    wire_t = 0;
    stim = 0;
    spi_mode = 0;
    trace_fd = 0;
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
    trace_path = "";
    if (!$value$plusargs("PROG=%s", prog_name)) prog_name = "unknown";
    if (!$value$plusargs("HEX=%s", hex_path)) hex_path = "program.hex";
    if (!$value$plusargs("TRACE=%s", trace_path)) trace_path = "";
    if (!$value$plusargs("RUN=%d", run_cycles)) run_cycles = 800;
    if (!$value$plusargs("SEED=%d", seed)) seed = 1;
    if (!$value$plusargs("INJECT=%d", inject)) inject = 0;
    if (!$value$plusargs("INJECT_CYCLE=%d", inject_cycle)) inject_cycle = 40;
    if (!$value$plusargs("MASK=%d", mask)) mask = 1;
    if (!$value$plusargs("TX0=%d", tx0)) tx0 = -1;
    if (!$value$plusargs("TXN=%d", txn)) txn = 0;
    if (!$value$plusargs("TXW=%h", txw)) txw = 64'd0;
    if (!$value$plusargs("CRC8=%d", crc8)) crc8 = 0;
    if (!$value$plusargs("STIM=%d", stim)) stim = 0;
    if (!$value$plusargs("CRC32=%d", crc32)) crc32 = 0;
    if (!$value$plusargs("BUFCTL=%d", bufctl)) bufctl = -1;
    if (!$value$plusargs("BUFSTART=%d", bufstart)) bufstart = 0;
    if (!$value$plusargs("TXLEN=%d", txlen)) txlen = 0;
    if (!$value$plusargs("RXLEN=%d", rxlen)) rxlen = 0;
    if (!$value$plusargs("WIRELEN=%d", wirelen)) wirelen = 0;
    if (!$value$plusargs("SPIMODE=%d", spi_mode)) spi_mode = 0;
    if (trace_path != "") trace_fd = $fopen(trace_path, "w");
    load_hex;
    for (load_i = 0; load_i < 256; load_i = load_i + 1) fill_word(load_i[7:0], 16'h0000);
    settle(8);
    rst_n = 1'b1;
    settle(8);
    if (stim == 1) uio_in = 8'h02;
    if (stim == 3) uio_in = 8'h03;
    if (stim == 5) uio_in = 8'h01;
    if (stim >= 9) uio_in = 8'hFF;
    set_ui_bit(3, 0);
    settle(8);
    // Back-door zero fill, then load every non-zero word through the host port.
    for (load_i = 0; load_i < 256; load_i = load_i + 1) begin
      if (words[load_i] != 16'h0000) host_wr_imem(load_i[7:0], words[load_i]);
    end
    host_cmd1(8'h0A);
    if (crc8 == 2) begin
      // CRC-8, poly 0x31 reflected, as the frame guard uses it.
      host_wr_crc_word(8'h00, 32'h0000008C);
      host_wr_crc_word(8'h01, 32'h000000FF);
      host_wr_crc_word(8'h02, 32'h00000000);
      host_wr_crc_word(8'h03, 32'h00000048);
    end else if (crc8 != 0) begin
      host_wr_crc8(8'h00);
      host_wr_crc8(8'h01);
    end
    if (crc32 != 0) begin
      host_wr_crc_word(8'h00, 32'hEDB88320);
      host_wr_crc_word(8'h01, 32'hFFFFFFFF);
      host_wr_crc_word(8'h02, (crc32 == 1) ? 32'hFFFFFFFF : 32'hDEBB20E3);
      host_wr_crc_word(8'h03, 32'h00000060);
    end
    if (bufctl >= 0) begin
      host_begin;
      xfer_byte(8'h11);
      xfer_byte(bufctl[7:0]);
      xfer_byte(bufstart[7:0]);
      host_end;
    end
    if (tx0 >= 0) host_tx_push(8'h00, tx0[7:0]);
    // Lane 0 bytes, first byte in the top bits. The FIFO holds four; the rest follow
    // while the program runs.
    for (tx_i = 0; tx_i < txn && tx_i < 4; tx_i = tx_i + 1)
      host_tx_push(8'h00, txw[8*(txn-1-tx_i) +: 8]);
    host_cmd2(8'h08, mask[7:0]);
    set_ui_bit(3, 1);
    settle(8);
    for (tx_i = 4; tx_i < txn; tx_i = tx_i + 1)
      host_tx_push(8'h00, txw[8*(txn-1-tx_i) +: 8]);
    if (stim == 5) begin
      settle(16);
      set_ui_bit(5, 1);
    end
    if (txlen > 0) host_tx_frame(txlen);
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
    if (rxlen > 0) host_rx_burst(rxlen);
    if (trace_fd != 0) $fclose(trace_fd);
    $display("PASS program=%0s cycles=%0d seed=%0d", prog_name, cycle, seed);
    $finish;
  end
endmodule
