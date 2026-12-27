// Host SPI command constants. Kept separate from the instruction ISA so each
// module includes only the symbols it uses.

localparam [7:0] PE_H_NOP      = 8'h00;
localparam [7:0] PE_H_ID       = 8'h01;
localparam [7:0] PE_H_WR_IMEM  = 8'h02;
localparam [7:0] PE_H_RD_IMEM  = 8'h03;
localparam [7:0] PE_H_WR_CFG   = 8'h04;
localparam [7:0] PE_H_RD_STAT  = 8'h05;
localparam [7:0] PE_H_TX_PUSH  = 8'h06;
localparam [7:0] PE_H_RX_POP   = 8'h07;
localparam [7:0] PE_H_START    = 8'h08;
localparam [7:0] PE_H_HALT     = 8'h09;
localparam [7:0] PE_H_ENG_RST  = 8'h0A;
localparam [7:0] PE_H_RD_TS    = 8'h0B;
localparam [7:0] PE_H_WR_CRC   = 8'h0C;
localparam [7:0] PE_H_WR_EDGE  = 8'h0D;
localparam [7:0] PE_H_RD_FAULT = 8'h0E;
localparam [7:0] PE_H_TX_BURST = 8'h0F;
localparam [7:0] PE_H_RX_BURST = 8'h10;
localparam [7:0] PE_H_BUF_CFG  = 8'h11;
localparam [7:0] PE_H_RD_LEVEL = 8'h12;
localparam [7:0] PE_H_WR_IMEM_LANE = 8'h13;
localparam [7:0] PE_H_RD_IMEM_LANE = 8'h14;

localparam [15:0] PE_ID_MAGIC = 16'hD2C2;
