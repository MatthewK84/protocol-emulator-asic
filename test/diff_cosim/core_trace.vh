// One line per clock for `pe-toolchain cosim`: the inputs the core will sample
// on the next rising edge, then the full architectural state after the last one.
// Shared by tb_diff.v and tb_fuzz.v. Expects `gold`, `clk`, and `trace_fd`.
`define C gold.u_core
`define L0 gold.u_core.u_lane0
`define L1 gold.u_core.u_lane1
  integer trace_load;
  initial trace_load = -1;

  always @(negedge clk) begin
    if (trace_fd != 0) begin
      $fwrite(trace_fd, "%0d %b %h %h %b %b %h %h %h %h %h %h %h %h %b %h %b %h %h",
              trace_load, `C.core_rst_n, `C.ui_sync, `C.uio_sync,
              {`C.buf_cfg_we, `C.tx_flush, `C.imem_we, `C.cfg_we, `C.edge_we, `C.crc_we, `C.eng_rst_pulse,
               `C.halt_pulse, `C.start_pulse, `C.rx_pop, `C.tx_push},
              {`C.lane_mask, `C.cfg_lane, `C.edge_lane, `C.crc_lane, `C.rx_lane, `C.tx_lane},
              `C.tx_data, `C.crc_field, `C.crc_word, `C.edge_cfg_w,
              `C.cfg_idx, `C.cfg_data, `C.imem_addr, `C.imem_wdata,
              `C.u_host.byte_stb && `C.u_host.active && (`C.u_host.byte_idx == 3'd0),
              `C.u_host.byte_in, ena, `C.buf_ctrl, `C.buf_start);
      $fwrite(trace_fd, " | %h %h %h %h %h",
              g_uo[7:2], g_uio, g_oe, `C.u_trig.lines, `C.cycle_cnt);
      $fwrite(trace_fd, " %h %h %h %h %h %h %h %h",
              `L0.pc, {`L0.u_rf.r7, `L0.u_rf.r6, `L0.u_rf.r5, `L0.u_rf.r4,
                       `L0.u_rf.r3, `L0.u_rf.r2, `L0.u_rf.r1, `L0.u_rf.r0},
              {`L0.cutthru, `L0.tmo_flag, `L0.fault, `L0.halted}, `C.u_tx0.level,
              `C.u_rx0.level, `L0.u_crc.crc, `L0.u_wd.count, `L0.ts_cap);
      $fwrite(trace_fd, " %h %h %h %h %h %h %h %h",
              `L1.pc, {`L1.u_rf.r7, `L1.u_rf.r6, `L1.u_rf.r5, `L1.u_rf.r4,
                       `L1.u_rf.r3, `L1.u_rf.r2, `L1.u_rf.r1, `L1.u_rf.r0},
              {`L1.cutthru, `L1.tmo_flag, `L1.fault, `L1.halted}, `C.u_tx1.level,
              `C.u_rx1.level, `L1.u_crc.crc, `L1.u_wd.count, `L1.ts_cap);
      $fwrite(trace_fd, " %h %h %h\n", g_buf_cfg, g_txb, g_rxb);
      trace_load = -1;
    end
  end
`undef C
`undef L0
`undef L1

  // Back-door write of one instruction word into every memory copy.
  task fill_word;
    input [7:0]  addr;
    input [15:0] word;
    begin
      gold.u_core.u_imem.sram0.i_SRAM_1P_behavioral_bm_bist.memory[addr] = word;
      gold.u_core.u_imem.sram1.i_SRAM_1P_behavioral_bm_bist.memory[addr] = word;
      hc.hc_pe_core_dbg.imem0[addr] = word;
      hc.hc_pe_core_dbg.imem1[addr] = word;
    end
  endtask
