`timescale 1ns / 1ps
// One cycle-exact programmable pin engine. Rule 4 exception: the execute
// case is kept in one module so the single-cycle ISA semantics stay obvious.
`default_nettype none

module pe_lane #(
    parameter RESET_PC = 8'd0
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        run_en,
    input  wire        start,
    input  wire        halt_req,
    input  wire        eng_reset,
    input  wire [15:0] instr,
    output reg  [7:0]  pc,
    output reg  [7:0]  npc,
    input  wire [3:0]  pin_in,
    output reg  [3:0]  pin_out,
    output reg  [3:0]  pin_oe,
    input  wire        tx_empty,
    input  wire        tx_full,
    input  wire [7:0]  tx_rdata,
    output wire        tx_pop,
    input  wire        rx_empty,
    input  wire        rx_full,
    output wire        rx_push,
    output wire [7:0]  rx_wdata,
    input  wire [2:0]  tx_level,
    input  wire [2:0]  rx_level,
    input  wire [3:0]  trig_in,
    output reg  [3:0]  trig_set,
    output reg  [3:0]  trig_clr,
    input  wire [15:0] cycle_cnt,
    input  wire [31:0] crc_poly,
    input  wire [31:0] crc_init,
    input  wire [31:0] crc_xor,
    input  wire [5:0]  crc_width,
    input  wire        crc_refin,
    input  wire        crc_refout,
    input  wire [7:0]  edge_cfg,
    input  wire        cfg_we,
    input  wire [2:0]  cfg_idx,
    input  wire [7:0]  cfg_data,
    output reg         halted,
    output reg         fault,
    output reg         tmo_flag,
    output reg  [15:0] ts_cap,
    output reg         cutthru,
    output wire        fifo_stall
);
  `include "pe_isa.vh"

  localparam [2:0] ST_HALT  = 3'd0;
  localparam [2:0] ST_EXEC  = 3'd1;
  localparam [2:0] ST_DELAY = 3'd2;
  localparam [2:0] ST_WAIT  = 3'd3;
  localparam [2:0] ST_FIFO  = 3'd4;
  localparam [2:0] ST_TRIG  = 3'd5;
  localparam [2:0] ST_SYNC  = 3'd6;

  reg [2:0]  state;
  reg [3:0]  pin_prev;
  reg [1:0]  jmp_pin;
  reg [15:0] delay_cnt;
  reg        fifo_is_pull;
  reg [1:0]  wait_mode;
  reg [1:0]  wait_pin;
  reg        wait_pol;
  reg [1:0]  trig_id;
  reg        sync_wait_edge;
  reg [1:0]  sync_pin;
  reg        last_pin;
  reg        edge_clear;

  wire [4:0] opcode;
  wire [2:0] f_rrr;
  wire [2:0] f_sss;
  wire [1:0] f_pin;
  wire       f_bit;
  wire [7:0] f_imm8;
  wire [4:0] f_imm5;
  wire [1:0] f_mode2;
  wire       illegal;

  wire [7:0] acc, xreg, yreg, osr, isr, cnt, wdl, wdh, rf_rdata, rf_rdata2;
  reg        rf_we;
  reg [2:0]  rf_waddr;
  reg [7:0]  rf_wdata;
  wire [7:0] alu_y;
  wire [7:0] alu_r;
  wire       wd_exp;
  wire [15:0] wd_remain;
  wire [31:0] crc_raw, crc_out;
  wire       es_rise, es_fall, es_any, es_nrzi, es_drop, es_stuff, es_man, es_viol, es_maj;
  wire [2:0] es_ones;
  wire       local_rst_n;

  assign local_rst_n = rst_n && !eng_reset;
  assign alu_y = yreg;
  assign fifo_stall = (state == ST_FIFO);

  // Side-effect strobes act on the edge that ends the issuing instruction, so
  // the next instruction always sees the updated FIFO, CRC, and watchdog state.
  wire active    = local_rst_n && !halted && run_en && !halt_req && !start;
  wire delay_bad = (opcode == PE_OP_DELAY) && !instr[10] && (instr[9:8] == 2'd3);
  wire exec_ok   = active && (state == ST_EXEC) && !illegal && !delay_bad;
  wire ex_fifo   = exec_ok && (opcode == PE_OP_FIFO);
  wire ex_crc    = exec_ok && (opcode == PE_OP_CRC);
  wire ex_sync   = exec_ok && (opcode == PE_OP_SYNC);
  wire fifo_go   = ex_fifo || (active && (state == ST_FIFO));
  wire fifo_pull = (state == ST_FIFO) ? fifo_is_pull : instr[10];
  wire fifo_rdy  = fifo_pull ? !tx_empty : !rx_full;
  wire imm_hit   = (instr[10:9] == PE_WAIT_LVL)  ? (pin_in[instr[8:7]] == instr[6]) :
                   (instr[10:9] == PE_WAIT_RISE) ? ( pin_in[instr[8:7]] && !pin_prev[instr[8:7]]) :
                   (instr[10:9] == PE_WAIT_FALL) ? (!pin_in[instr[8:7]] &&  pin_prev[instr[8:7]]) :
                                                   (pin_in[instr[8:7]] != pin_prev[instr[8:7]]);

  assign tx_pop   = fifo_go && fifo_pull && !tx_empty;
  assign rx_push  = fifo_go && !fifo_pull && !rx_full;
  assign rx_wdata = isr;

  wire crc_init_p = ex_crc && (instr[10:9] == PE_CRC_INIT);
  wire crc_step_p = ex_crc && ((instr[10:9] == PE_CRC_STEP_ACC) ||
                               (instr[10:9] == PE_CRC_STEP_PIN));
  wire crc_step_b = (instr[10:9] == PE_CRC_STEP_PIN) ? pin_in[instr[8:7]] : acc[0];

  wire wd_tick = active && ((state == ST_WAIT) || (state == ST_FIFO) ||
                            (state == ST_TRIG) || (state == ST_SYNC));
  wire wd_load = (exec_ok && (opcode == PE_OP_WAIT) && !imm_hit) ||
                 (ex_fifo && !fifo_rdy && !cutthru) ||
                 (exec_ok && (opcode == PE_OP_TRIG) && instr[10]) ||
                 (ex_sync && (f_rrr == PE_SYNC_EDGE));

  wire bit_man    = (f_rrr == PE_SYNC_MAN);
  wire bit_strobe = ex_sync && (bit_man || (f_rrr == PE_SYNC_NRZI));
  wire bit_clear  = ex_sync && (f_rrr == PE_SYNC_RST);

  pe_decode u_dec (
      .instr(instr), .opcode(opcode), .f_rrr(f_rrr), .f_sss(f_sss),
      .f_pin(f_pin), .f_bit(f_bit), .f_imm8(f_imm8), .f_imm5(f_imm5),
      .f_mode2(f_mode2), .illegal(illegal)
  );

  pe_regfile u_rf (
      .clk(clk), .rst_n(local_rst_n), .we(rf_we), .waddr(rf_waddr),
      .wdata(rf_wdata), .raddr(f_rrr), .rdata(rf_rdata),
      .raddr2(f_sss), .rdata2(rf_rdata2),
      .acc(acc), .xreg(xreg), .yreg(yreg), .osr(osr), .isr(isr),
      .cnt(cnt), .wdl(wdl), .wdh(wdh)
  );

  pe_alu u_alu (
      .op(f_rrr), .a(rf_rdata2), .y(alu_y), .imm5(f_imm5), .result(alu_r)
  );

  pe_watchdog u_wd (
      .clk(clk), .rst_n(local_rst_n), .load(wd_load), .tick(wd_tick),
      .load_val({wdh, wdl}), .expired(wd_exp), .remain(wd_remain)
  );

  pe_crc u_crc (
      .clk(clk), .rst_n(local_rst_n), .init_pulse(crc_init_p),
      .step_pulse(crc_step_p), .step_bit(crc_step_b),
      .poly(crc_poly), .init_val(crc_init), .xorout(crc_xor),
      .width(crc_width), .refin(crc_refin), .refout(crc_refout),
      .crc_raw(crc_raw), .crc_out(crc_out)
  );

  pe_edge_sync u_es (
      .clk(clk), .rst_n(local_rst_n), .sample_en(run_en && !halted),
      .pin_sample(pin_in[sync_pin]), .clear(edge_clear),
      .osr_cfg(edge_cfg[2:0]), .bit_strobe(bit_strobe), .bit_man(bit_man),
      .bit_pin(pin_in[instr[1:0]]), .bit_clear(bit_clear),
      .rise(es_rise), .fall(es_fall), .any_edge(es_any),
      .nrzi_bit(es_nrzi), .stuff_drop(es_drop), .stuff_err(es_stuff),
      .man_bit(es_man), .man_viol(es_viol), .maj_bit(es_maj), .ones_run(es_ones)
  );

  wire pin_sel = pin_in[f_pin];
  wire wait_pin_v = pin_in[wait_pin];
  wire wait_prev_v = pin_prev[wait_pin];
  wire wait_lvl_hit = (wait_pin_v == wait_pol);
  wire wait_rise_hit = wait_pin_v && !wait_prev_v;
  wire wait_fall_hit = !wait_pin_v && wait_prev_v;
  wire wait_edge_hit = wait_pin_v != wait_prev_v;
  wire wait_hit = (wait_mode == PE_WAIT_LVL)  ? wait_lvl_hit :
                  (wait_mode == PE_WAIT_RISE) ? wait_rise_hit :
                  (wait_mode == PE_WAIT_FALL) ? wait_fall_hit : wait_edge_hit;

  wire [7:0] status_byte = {fault, last_pin, rx_full, rx_empty,
                            tx_full, tx_empty, tmo_flag, (acc == 8'd0)};
  wire [7:0] fifo_stat = {1'b0, rx_level, 1'b0, tx_level};

  wire jmp_pin_v = pin_in[jmp_pin];
  wire jmp_take = (f_rrr == PE_JMP_AL)   ? 1'b1 :
                  (f_rrr == PE_JMP_Z)    ? (acc == 8'd0) :
                  (f_rrr == PE_JMP_NZ)   ? (acc != 8'd0) :
                  (f_rrr == PE_JMP_PIN)  ? jmp_pin_v :
                  (f_rrr == PE_JMP_NPIN) ? !jmp_pin_v :
                  (f_rrr == PE_JMP_TMO)  ? tmo_flag :
                  (f_rrr == PE_JMP_NTMO) ? !tmo_flag : !tx_empty;

  function [15:0] delay_value;
    input [10:0] ins;
    input [7:0] xv;
    input [7:0] yv;
    begin
      if (ins[10]) begin
        delay_value = (ins[6:0] == 7'd0) ? 16'd128 : {9'd0, ins[6:0]};
      end else if (ins[9:8] == 2'd0) begin
        delay_value = (ins[7:0] == 8'd0) ? 16'd256 : {8'd0, ins[7:0]};
      end else if (ins[9:8] == 2'd1) begin
        delay_value = (xv == 8'd0) ? 16'd256 : {8'd0, xv};
      end else if (ins[9:8] == 2'd2) begin
        delay_value = ({yv, xv} == 16'd0) ? 16'd65535 : {yv, xv};
      end else begin
        delay_value = 16'd1;
      end
    end
  endfunction

  // Prefetch address for the synchronous SRAM. It is the PC that will be
  // current after this cycle, so the registered SRAM output matches PC.
  always @(*) begin
    npc = pc;
    if (active) begin
      case (state)
        ST_DELAY: npc = (delay_cnt <= 16'd1) ? (pc + 8'd1) : pc;
        ST_WAIT:  npc = (wait_hit || wd_exp) ? (pc + 8'd1) : pc;
        ST_FIFO: begin
          if ((fifo_is_pull && !tx_empty) || (!fifo_is_pull && !rx_full) || wd_exp)
            npc = pc + 8'd1;
          else
            npc = pc;
        end
        ST_TRIG: npc = (trig_in[trig_id] || wd_exp) ? (pc + 8'd1) : pc;
        ST_SYNC: npc = ((!sync_wait_edge || es_any) || wd_exp) ? (pc + 8'd1) : pc;
        ST_EXEC: begin
          if (illegal || delay_bad) begin
            npc = pc;
          end else if (opcode == PE_OP_JMP) begin
            npc = jmp_take ? f_imm8 : (pc + 8'd1);
          end else if (opcode == PE_OP_DJNZ) begin
            npc = (rf_rdata != 8'd1) ? f_imm8 : (pc + 8'd1);
          end else if (opcode == PE_OP_HALT) begin
            npc = pc;
          end else if (opcode == PE_OP_DELAY) begin
            npc = (delay_value(instr[10:0], xreg, yreg) <= 16'd1) ? (pc + 8'd1) : pc;
          end else if (opcode == PE_OP_WAIT) begin
            if (imm_hit)
              npc = pc + 8'd1;
            else
              npc = pc;
          end else if (opcode == PE_OP_FIFO) begin
            if (cutthru || (instr[10] && !tx_empty) || (!instr[10] && !rx_full))
              npc = pc + 8'd1;
            else
              npc = pc;
          end else if ((opcode == PE_OP_TRIG) && instr[10]) begin
            npc = pc;
          end else if ((opcode == PE_OP_SYNC) && (f_rrr == PE_SYNC_EDGE)) begin
            npc = pc;
          end else begin
            npc = pc + 8'd1;
          end
        end
        default: npc = pc;
      endcase
    end
  end

  always @(*) begin
    rf_we    = 1'b0;
    rf_waddr = 3'd0;
    rf_wdata = 8'd0;
    if (active) begin
      if ((state == ST_FIFO) && fifo_is_pull && !tx_empty) begin
        rf_we    = 1'b1;
        rf_waddr = PE_REG_OSR;
        rf_wdata = tx_rdata;
      end else if (exec_ok) begin
        case (opcode)
          PE_OP_OUT: begin
            rf_we    = 1'b1;
            rf_waddr = PE_REG_OSR;
            rf_wdata = f_bit ? {osr[6:0], 1'b0} : {1'b0, osr[7:1]};
          end
          PE_OP_IN: begin
            rf_we    = 1'b1;
            rf_waddr = PE_REG_ISR;
            rf_wdata = f_bit ? {isr[6:0], pin_sel} : {pin_sel, isr[7:1]};
          end
          PE_OP_LDI: begin
            rf_we    = 1'b1;
            rf_waddr = f_rrr;
            rf_wdata = f_imm8;
          end
          PE_OP_MOV: begin
            rf_we    = 1'b1;
            rf_waddr = f_rrr;
            rf_wdata = rf_rdata2;
          end
          PE_OP_ALU: begin
            rf_we    = 1'b1;
            rf_waddr = f_sss;
            rf_wdata = alu_r;
          end
          PE_OP_DJNZ: begin
            rf_we    = 1'b1;
            rf_waddr = f_rrr;
            rf_wdata = rf_rdata - 8'd1;
          end
          PE_OP_FIFO: begin
            if (instr[10] && !tx_empty) begin
              rf_we    = 1'b1;
              rf_waddr = PE_REG_OSR;
              rf_wdata = tx_rdata;
            end
          end
          PE_OP_CRC: begin
            if (instr[10:9] == PE_CRC_READ) begin
              rf_we    = 1'b1;
              rf_waddr = PE_REG_ACC;
              rf_wdata = crc_out[7:0];
            end
          end
          PE_OP_SYNC: begin
            if ((f_rrr != PE_SYNC_RST) && (f_rrr != PE_SYNC_EDGE)) begin
              rf_we    = 1'b1;
              rf_waddr = PE_REG_ACC;
              rf_wdata = (f_rrr == PE_SYNC_NRZI) ? {7'd0, es_nrzi} :
                         (f_rrr == PE_SYNC_STUF) ? {6'd0, es_drop, es_stuff} :
                         (f_rrr == PE_SYNC_MAN)  ? {6'd0, es_viol, es_man} :
                                                   {7'd0, es_maj};
            end
          end
          PE_OP_GET: begin
            rf_we    = 1'b1;
            rf_waddr = f_rrr;
            case (instr[7:5])
              PE_GET_STATUS: rf_wdata = status_byte;
              PE_GET_TSL:    rf_wdata = ts_cap[7:0];
              PE_GET_TSH:    rf_wdata = ts_cap[15:8];
              PE_GET_CRC0:   rf_wdata = crc_out[7:0];
              PE_GET_CRC1:   rf_wdata = crc_out[15:8];
              PE_GET_CRC2:   rf_wdata = crc_out[23:16];
              PE_GET_CRC3:   rf_wdata = crc_out[31:24];
              default:       rf_wdata = fifo_stat;
            endcase
          end
          default: begin
            rf_we = 1'b0;
          end
        endcase
      end
    end
  end

  always @(posedge clk) begin
    if (!rst_n || eng_reset) begin
      state         <= ST_HALT;
      pc            <= RESET_PC;
      pin_out       <= 4'd0;
      pin_oe        <= 4'd0;
      pin_prev      <= 4'd0;
      jmp_pin       <= 2'd0;
      delay_cnt     <= 16'd0;
      fifo_is_pull  <= 1'b0;
      wait_mode     <= 2'd0;
      wait_pin      <= 2'd0;
      wait_pol      <= 1'b0;
      trig_id       <= 2'd0;
      sync_wait_edge<= 1'b0;
      sync_pin      <= 2'd0;
      last_pin      <= 1'b0;
      halted        <= 1'b1;
      fault         <= 1'b0;
      tmo_flag      <= 1'b0;
      ts_cap        <= 16'd0;
      cutthru       <= 1'b0;
      trig_set      <= 4'd0;
      trig_clr      <= 4'd0;
      edge_clear    <= 1'b1;
    end else begin
      trig_set   <= 4'd0;
      trig_clr   <= 4'd0;
      edge_clear <= 1'b0;
      pin_prev   <= pin_in;

      if (cfg_we) begin
        if (cfg_idx == PE_CFG_JMPPIN) begin
          jmp_pin <= cfg_data[1:0];
        end else if (cfg_idx == PE_CFG_CUTTHRU) begin
          cutthru <= cfg_data[0];
        end
      end

      if (halt_req) begin
        halted <= 1'b1;
        state  <= ST_HALT;
      end else if (start) begin
        halted <= 1'b0;
        state  <= ST_EXEC;
      end else if (!halted && run_en) begin
        case (state)
          ST_HALT: begin
            state <= ST_HALT;
          end

          ST_DELAY: begin
            if (delay_cnt <= 16'd1) begin
              state <= ST_EXEC;
              pc    <= pc + 8'd1;
            end else begin
              delay_cnt <= delay_cnt - 16'd1;
            end
          end

          ST_WAIT: begin
            if (wait_hit) begin
              tmo_flag <= 1'b0;
              state    <= ST_EXEC;
              pc       <= pc + 8'd1;
            end else if (wd_exp) begin
              tmo_flag <= 1'b1;
              state    <= ST_EXEC;
              pc       <= pc + 8'd1;
            end
          end

          ST_FIFO: begin
            if (fifo_is_pull && !tx_empty) begin
              tmo_flag <= 1'b0;
              state    <= ST_EXEC;
              pc       <= pc + 8'd1;
            end else if (!fifo_is_pull && !rx_full) begin
              tmo_flag <= 1'b0;
              state    <= ST_EXEC;
              pc       <= pc + 8'd1;
            end else if (wd_exp) begin
              tmo_flag <= 1'b1;
              state    <= ST_EXEC;
              pc       <= pc + 8'd1;
            end
          end

          ST_TRIG: begin
            if (trig_in[trig_id]) begin
              tmo_flag <= 1'b0;
              state    <= ST_EXEC;
              pc       <= pc + 8'd1;
            end else if (wd_exp) begin
              tmo_flag <= 1'b1;
              state    <= ST_EXEC;
              pc       <= pc + 8'd1;
            end
          end

          ST_SYNC: begin
            if (!sync_wait_edge || es_any) begin
              tmo_flag <= 1'b0;
              state    <= ST_EXEC;
              pc       <= pc + 8'd1;
            end else if (wd_exp) begin
              tmo_flag <= 1'b1;
              state    <= ST_EXEC;
              pc       <= pc + 8'd1;
            end
          end

          default: begin // ST_EXEC
            if (illegal || delay_bad) begin
              fault  <= 1'b1;
              halted <= 1'b1;
              state  <= ST_HALT;
            end else begin
              case (opcode)
                PE_OP_NOP: pc <= pc + 8'd1;

                PE_OP_SET: begin
                  pin_out[f_pin] <= f_bit;
                  pc <= pc + 8'd1;
                end

                PE_OP_OE: begin
                  pin_oe[f_pin] <= f_bit;
                  pc <= pc + 8'd1;
                end

                PE_OP_OUT: begin
                  if (!f_bit) begin
                    pin_out[f_pin] <= osr[0];
                  end else begin
                    pin_out[f_pin] <= osr[7];
                  end
                  pc <= pc + 8'd1;
                end

                PE_OP_IN: begin
                  last_pin <= pin_sel;
                  pc <= pc + 8'd1;
                end

                PE_OP_WAIT: begin
                  wait_mode <= instr[10:9];
                  wait_pin  <= instr[8:7];
                  wait_pol  <= instr[6];
                  if (imm_hit) begin
                    tmo_flag <= 1'b0;
                    pc       <= pc + 8'd1;
                  end else begin
                    tmo_flag <= 1'b0;
                    state    <= ST_WAIT;
                  end
                end

                PE_OP_DELAY: begin
                  if (instr[10]) begin
                    pin_out[instr[9:8]] <= instr[7];
                  end
                  if (delay_value(instr[10:0], xreg, yreg) <= 16'd1) begin
                    pc <= pc + 8'd1;
                  end else begin
                    delay_cnt <= delay_value(instr[10:0], xreg, yreg) - 16'd1;
                    state     <= ST_DELAY;
                  end
                end

                PE_OP_LDI: begin
                  pc       <= pc + 8'd1;
                end

                PE_OP_MOV: begin
                  pc       <= pc + 8'd1;
                end

                PE_OP_ALU: begin
                  pc       <= pc + 8'd1;
                end

                PE_OP_JMP: begin
                  pc <= jmp_take ? f_imm8 : (pc + 8'd1);
                end

                PE_OP_DJNZ: begin
                  pc       <= (rf_rdata != 8'd1) ? f_imm8 : (pc + 8'd1);
                end

                PE_OP_FIFO: begin
                  fifo_is_pull <= instr[10];
                  if (instr[10] && !tx_empty) begin
                    tmo_flag <= 1'b0;
                    pc       <= pc + 8'd1;
                  end else if (!instr[10] && !rx_full) begin
                    tmo_flag <= 1'b0;
                    pc       <= pc + 8'd1;
                  end else if (cutthru) begin
                    // Fail-fast: cut-through framing never queues on FIFO back-pressure.
                    tmo_flag <= 1'b1;
                    pc       <= pc + 8'd1;
                  end else begin
                    state   <= ST_FIFO;
                  end
                end

                PE_OP_TRIG: begin
                  if (!instr[10]) begin
                    if (instr[7]) begin
                      trig_clr[instr[9:8]] <= 1'b1;
                    end else begin
                      trig_set[instr[9:8]] <= 1'b1;
                    end
                    pc <= pc + 8'd1;
                  end else begin
                    trig_id <= instr[9:8];
                    state   <= ST_TRIG;
                  end
                end

                PE_OP_CRC: pc <= pc + 8'd1;

                PE_OP_TSCAP: begin
                  ts_cap <= cycle_cnt;
                  pc     <= pc + 8'd1;
                end

                PE_OP_SYNC: begin
                  sync_pin <= instr[1:0];
                  case (f_rrr)
                    PE_SYNC_RST: begin
                      edge_clear <= 1'b1;
                      pc <= pc + 8'd1;
                    end
                    PE_SYNC_EDGE: begin
                      sync_wait_edge <= 1'b1;
                      state   <= ST_SYNC;
                    end
                    PE_SYNC_NRZI: begin
                      pc <= pc + 8'd1;
                    end
                    PE_SYNC_STUF: begin
                      pc <= pc + 8'd1;
                    end
                    PE_SYNC_MAN: begin
                      pc <= pc + 8'd1;
                    end
                    default: begin
                      pc <= pc + 8'd1;
                    end
                  endcase
                end

                PE_OP_HALT: begin
                  halted <= 1'b1;
                  state  <= ST_HALT;
                end

                PE_OP_CFG: begin
                  if (f_rrr == PE_CFG_JMPPIN) begin
                    jmp_pin <= f_imm8[1:0];
                  end else if (f_rrr == PE_CFG_CUTTHRU) begin
                    cutthru <= f_imm8[0];
                  end
                  pc <= pc + 8'd1;
                end

                PE_OP_GET: begin
                  pc <= pc + 8'd1;
                end

                default: begin
                  fault  <= 1'b1;
                  halted <= 1'b1;
                  state  <= ST_HALT;
                end
              endcase
            end
          end
        endcase
      end
    end
  end

`ifdef FORMAL
  reg f_past_valid;
  initial f_past_valid = 1'b0;
  always @(*) if (!f_past_valid) assume (!rst_n);
  always @(posedge clk) f_past_valid <= 1'b1;

  always @(posedge clk) begin
    if (f_past_valid) begin
      assert (state <= ST_SYNC);
      assert (halted == (state == ST_HALT));
      if (state == ST_SYNC) assert (sync_wait_edge);
      if (state == ST_DELAY) assert (delay_cnt != 16'd0);
    end
    if (f_past_valid && !$past(local_rst_n)) begin
      assert (halted == 1'b1);
      assert (pin_oe == 4'd0);
    end
    // An instruction issued in cut-through mode never enters the FIFO stall.
    if (f_past_valid && $past(local_rst_n) && $past(cutthru) &&
        ($past(state) == ST_EXEC)) begin
      assert (fifo_stall == 1'b0);
    end
  end
`endif

  wire _unused = &{tx_full, wd_remain, crc_raw, es_rise, es_fall, es_ones,
                   edge_cfg[7:3], rf_rdata, cfg_data[7:1], f_mode2,
                   PE_REG_X, PE_REG_Y, PE_REG_CNT, PE_REG_WDL, PE_REG_WDH,
                   PE_ALU_SHL, PE_ALU_SHR, PE_ALU_AND, PE_ALU_OR, PE_ALU_XOR,
                   PE_ALU_ADD, PE_ALU_SUB, PE_ALU_NOT, PE_JMP_TXNE, PE_CRC_READ,
                   PE_SYNC_MAJ, PE_GET_FIFOST, PE_CFG_SHIFTDIR, PE_IMEM_DEPTH,
                   PE_FIFO_DEPTH, PE_WAIT_EDGE, PE_CRC_STEP_ACC, cnt, 1'b0};
endmodule
