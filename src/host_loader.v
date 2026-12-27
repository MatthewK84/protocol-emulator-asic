`timescale 1ns / 1ps
// SPI-like host loader. Mode 0, MSB first. Pins are already 2FF-synchronized.
// Illegal opcodes set sticky_fault and produce no architectural side effects.
`default_nettype none

module host_loader (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        sck,
    input  wire        cs_n,
    input  wire        mosi,
    output reg         miso,
    output reg         ready,
    output reg         imem_we,
    output reg  [7:0]  imem_addr,
    output reg  [15:0] imem_wdata,
    input  wire [15:0] imem_rdata,
    output reg         cfg_we,
    output reg         cfg_lane,
    output reg  [2:0]  cfg_idx,
    output reg  [7:0]  cfg_data,
    output reg         tx_push,
    output reg         tx_lane,
    output reg  [7:0]  tx_data,
    input  wire        tx_full0,
    input  wire        tx_full1,
    output reg         rx_pop,
    output reg         rx_lane,
    input  wire [7:0]  rx_data0,
    input  wire [7:0]  rx_data1,
    input  wire        rx_empty0,
    input  wire        rx_empty1,
    output reg         start_pulse,
    output reg         halt_pulse,
    output reg         eng_rst_pulse,
    output reg  [1:0]  lane_mask,
    output reg         crc_we,
    output reg         crc_lane,
    output reg  [1:0]  crc_field,
    output reg  [31:0] crc_word,
    output reg         edge_we,
    output reg         edge_lane,
    output reg  [7:0]  edge_cfg,
    input  wire [7:0]  status_byte,
    input  wire [7:0]  fault_byte,
    input  wire [15:0] ts0,
    input  wire [15:0] ts1,
    output reg         sticky_fault
);
  `include "pe_host.vh"

  reg       sck_d;
  reg       cs_d;
  reg [2:0] bit_cnt;
  reg [7:0] rx_shift;
  wire      rx_shift_hi = rx_shift[7];
  reg [7:0] tx_shift;
  reg [2:0] byte_idx;
  reg [7:0] cmd;
  reg [7:0] b1;
  reg [7:0] b2;
  reg [7:0] b3;
  reg [7:0] b4;
  reg [7:0] b5;
  reg       byte_stb;
  reg [7:0] byte_in;
  reg [7:0] resp;
  reg       load_resp;
  reg [1:0] rd_imem_wait;

  wire sck_rise =  sck && !sck_d;
  wire sck_fall = !sck &&  sck_d;
  wire cs_fall  = !cs_n &&  cs_d;
  wire active   = !cs_n;

  always @(posedge clk) begin
    if (!rst_n) begin
      sck_d <= 1'b0;
      cs_d  <= 1'b1;
    end else begin
      sck_d <= sck;
      cs_d  <= cs_n;
    end
  end

  // Shift MOSI on rising SCK; emit a byte strobe after 8 bits.
  always @(posedge clk) begin
    if (!rst_n) begin
      bit_cnt  <= 3'd0;
      rx_shift <= 8'd0;
      byte_stb <= 1'b0;
      byte_in  <= 8'd0;
    end else begin
      byte_stb <= 1'b0;
      if (!active) begin
        bit_cnt  <= 3'd0;
        rx_shift <= 8'd0;
      end else if (sck_rise) begin
        rx_shift <= {rx_shift[6:0], mosi};
        if (bit_cnt == 3'd7) begin
          bit_cnt  <= 3'd0;
          byte_stb <= 1'b1;
          byte_in  <= {rx_shift[6:0], mosi};
        end else begin
          bit_cnt <= bit_cnt + 3'd1;
        end
      end
    end
  end

  // Shift MISO on falling SCK. After a completed byte, load the next response.
  always @(posedge clk) begin
    if (!rst_n) begin
      miso      <= 1'b0;
      tx_shift  <= 8'd0;
      load_resp <= 1'b0;
    end else if (!active) begin
      miso      <= 1'b0;
      tx_shift  <= 8'd0;
      load_resp <= 1'b0;
    end else begin
      if (byte_stb) begin
        load_resp <= 1'b1;
      end
      if (sck_fall) begin
        if (load_resp) begin
          miso      <= resp[7];
          tx_shift  <= {resp[6:0], 1'b0};
          load_resp <= 1'b0;
        end else begin
          miso     <= tx_shift[7];
          tx_shift <= {tx_shift[6:0], 1'b0};
        end
      end
      if (cs_fall) begin
        miso     <= 1'b0;
        tx_shift <= 8'd0;
      end
    end
  end

  always @(posedge clk) begin
    if (!rst_n) begin
      ready         <= 1'b1;
      imem_we       <= 1'b0;
      imem_addr     <= 8'd0;
      imem_wdata    <= 16'd0;
      cfg_we        <= 1'b0;
      cfg_lane      <= 1'b0;
      cfg_idx       <= 3'd0;
      cfg_data      <= 8'd0;
      tx_push       <= 1'b0;
      tx_lane       <= 1'b0;
      tx_data       <= 8'd0;
      rx_pop        <= 1'b0;
      rx_lane       <= 1'b0;
      start_pulse   <= 1'b0;
      halt_pulse    <= 1'b0;
      eng_rst_pulse <= 1'b0;
      lane_mask     <= 2'd0;
      crc_we        <= 1'b0;
      crc_lane      <= 1'b0;
      crc_field     <= 2'd0;
      crc_word      <= 32'd0;
      edge_we       <= 1'b0;
      edge_lane     <= 1'b0;
      edge_cfg      <= 8'd0;
      sticky_fault  <= 1'b0;
      byte_idx      <= 3'd0;
      cmd           <= 8'd0;
      b1            <= 8'd0;
      b2            <= 8'd0;
      b3            <= 8'd0;
      b4            <= 8'd0;
      b5            <= 8'd0;
      resp          <= 8'd0;
      rd_imem_wait  <= 2'd0;
    end else begin
      imem_we       <= 1'b0;
      cfg_we        <= 1'b0;
      tx_push       <= 1'b0;
      rx_pop        <= 1'b0;
      start_pulse   <= 1'b0;
      halt_pulse    <= 1'b0;
      eng_rst_pulse <= 1'b0;
      crc_we        <= 1'b0;
      edge_we       <= 1'b0;
      ready         <= 1'b1;

      if (cs_fall) begin
        byte_idx     <= 3'd0;
        cmd          <= 8'd0;
        resp         <= 8'd0;
        rd_imem_wait <= 2'd0;
      end

      if (rd_imem_wait != 2'd0) begin
        if (rd_imem_wait == 2'd1) begin
          resp <= imem_rdata[15:8];
        end
        rd_imem_wait <= rd_imem_wait - 2'd1;
      end

      if (byte_stb && active) begin
        if (byte_idx == 3'd0) begin
          cmd      <= byte_in;
          byte_idx <= 3'd1;
          case (byte_in)
            PE_H_ID:       resp <= PE_ID_MAGIC[15:8];
            PE_H_RD_STAT:  resp <= status_byte;
            PE_H_RD_FAULT: resp <= fault_byte;
            PE_H_ENG_RST: begin
              eng_rst_pulse <= 1'b1;
              resp          <= 8'd0;
            end
            PE_H_NOP,
            PE_H_WR_IMEM, PE_H_RD_IMEM, PE_H_WR_CFG, PE_H_TX_PUSH,
            PE_H_RX_POP, PE_H_START, PE_H_HALT, PE_H_RD_TS,
            PE_H_WR_CRC, PE_H_WR_EDGE: resp <= 8'd0;
            default: begin
              sticky_fault <= 1'b1;
              resp         <= 8'd0;
            end
          endcase
        end else begin
          case (byte_idx)
            3'd1: b1 <= byte_in;
            3'd2: b2 <= byte_in;
            3'd3: b3 <= byte_in;
            3'd4: b4 <= byte_in;
            default: b5 <= byte_in;
          endcase
          if (byte_idx != 3'd7) begin
            byte_idx <= byte_idx + 3'd1;
          end else begin
            sticky_fault <= 1'b1;
          end

          if ((cmd == PE_H_RD_IMEM) && (byte_idx == 3'd1)) begin
            imem_addr    <= byte_in;
            rd_imem_wait <= 2'd2;
            resp         <= 8'd0;
          end else if ((cmd == PE_H_RD_IMEM) && (byte_idx == 3'd2)) begin
            resp <= imem_rdata[7:0];
          end else if ((cmd == PE_H_WR_IMEM) && (byte_idx == 3'd3)) begin
            imem_we    <= 1'b1;
            imem_addr  <= b1;
            imem_wdata <= {b2, byte_in};
            resp       <= 8'd0;
          end else if ((cmd == PE_H_WR_CFG) && (byte_idx == 3'd3)) begin
            if ((b1[7:1] != 7'd0) || (b2[7:3] != 5'd0)) begin
              sticky_fault <= 1'b1;
            end else begin
              cfg_we   <= 1'b1;
              cfg_lane <= b1[0];
              cfg_idx  <= b2[2:0];
              cfg_data <= byte_in;
            end
          end else if ((cmd == PE_H_TX_PUSH) && (byte_idx == 3'd2)) begin
            if (b1[7:1] != 7'd0) begin
              sticky_fault <= 1'b1;
            end else if (((b1[0] == 1'b0) && tx_full0) ||
                         ((b1[0] == 1'b1) && tx_full1)) begin
              sticky_fault <= 1'b1;
            end else begin
              tx_push <= 1'b1;
              tx_lane <= b1[0];
              tx_data <= byte_in;
            end
          end else if ((cmd == PE_H_RX_POP) && (byte_idx == 3'd1)) begin
            if (byte_in[7:1] != 7'd0) begin
              sticky_fault <= 1'b1;
              resp         <= 8'd0;
            end else begin
              rx_pop  <= !(byte_in[0] ? rx_empty1 : rx_empty0);
              rx_lane <= byte_in[0];
              resp    <= byte_in[0] ? (rx_empty1 ? 8'd0 : rx_data1)
                                    : (rx_empty0 ? 8'd0 : rx_data0);
            end
          end else if ((cmd == PE_H_START) && (byte_idx == 3'd1)) begin
            start_pulse <= 1'b1;
            lane_mask   <= byte_in[1:0];
          end else if ((cmd == PE_H_HALT) && (byte_idx == 3'd1)) begin
            halt_pulse <= 1'b1;
            lane_mask  <= byte_in[1:0];
          end else if ((cmd == PE_H_RD_TS) && (byte_idx == 3'd1)) begin
            if (byte_in[7:1] != 7'd0) begin
              sticky_fault <= 1'b1;
              resp         <= 8'd0;
            end else begin
              resp <= byte_in[0] ? ts1[15:8] : ts0[15:8];
            end
          end else if ((cmd == PE_H_RD_TS) && (byte_idx == 3'd2)) begin
            resp <= b1[0] ? ts1[7:0] : ts0[7:0];
          end else if ((cmd == PE_H_ID) && (byte_idx == 3'd1)) begin
            resp <= PE_ID_MAGIC[7:0];
          end else if ((cmd == PE_H_WR_CRC) && (byte_idx == 3'd6)) begin
            if ((b1[7:1] != 7'd0) || (b2[7:2] != 6'd0)) begin
              sticky_fault <= 1'b1;
            end else begin
              crc_we    <= 1'b1;
              crc_lane  <= b1[0];
              crc_field <= b2[1:0];
              crc_word  <= {b3, b4, b5, byte_in};
            end
          end else if ((cmd == PE_H_WR_EDGE) && (byte_idx == 3'd2)) begin
            if (b1[7:1] != 7'd0) begin
              sticky_fault <= 1'b1;
            end else begin
              edge_we   <= 1'b1;
              edge_lane <= b1[0];
              edge_cfg  <= byte_in;
            end
          end else begin
            resp <= 8'd0;
          end
        end
      end
    end
  end

`ifdef FORMAL
  reg f_past_valid;
  initial f_past_valid = 1'b0;
  always @(posedge clk) f_past_valid <= 1'b1;

  always @(posedge clk) begin
    if (f_past_valid && !$past(rst_n)) begin
      assert (sticky_fault == 1'b0);
      assert (imem_we == 1'b0);
    end
  end
`endif

  wire _unused_shift = rx_shift_hi;
endmodule
