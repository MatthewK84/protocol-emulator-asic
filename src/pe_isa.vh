// Dual-Engine Pin CPU v2 — shared ISA and host-protocol constants.
// Keep this file, toolchain/src/isa.rs, docs/architecture.md, and tests in lockstep.
// Typed localparams only. No token-pasting macros.

// Instruction opcodes occupy bits [15:11].
localparam [4:0] PE_OP_NOP   = 5'h00;
localparam [4:0] PE_OP_SET   = 5'h01;
localparam [4:0] PE_OP_OUT   = 5'h02;
localparam [4:0] PE_OP_OE    = 5'h03;
localparam [4:0] PE_OP_IN    = 5'h04;
localparam [4:0] PE_OP_WAIT  = 5'h05;
localparam [4:0] PE_OP_DELAY = 5'h06;
localparam [4:0] PE_OP_LDI   = 5'h07;
localparam [4:0] PE_OP_MOV   = 5'h08;
localparam [4:0] PE_OP_ALU   = 5'h09;
localparam [4:0] PE_OP_JMP   = 5'h0A;
localparam [4:0] PE_OP_DJNZ  = 5'h0B;
localparam [4:0] PE_OP_FIFO  = 5'h0C;
localparam [4:0] PE_OP_TRIG  = 5'h0D;
localparam [4:0] PE_OP_CRC   = 5'h0E;
localparam [4:0] PE_OP_TSCAP = 5'h0F;
localparam [4:0] PE_OP_SYNC  = 5'h10;
localparam [4:0] PE_OP_HALT  = 5'h11;
localparam [4:0] PE_OP_CFG   = 5'h12;
localparam [4:0] PE_OP_GET   = 5'h13;

// Register file indices used by LDI / MOV / ALU / DJNZ / GET.
localparam [2:0] PE_REG_ACC = 3'd0;
localparam [2:0] PE_REG_X   = 3'd1;
localparam [2:0] PE_REG_Y   = 3'd2;
localparam [2:0] PE_REG_OSR = 3'd3;
localparam [2:0] PE_REG_ISR = 3'd4;
localparam [2:0] PE_REG_CNT = 3'd5;
localparam [2:0] PE_REG_WDL = 3'd6;
localparam [2:0] PE_REG_WDH = 3'd7;

// ALU ops in ALU[10:8].
localparam [2:0] PE_ALU_SHL  = 3'd0;
localparam [2:0] PE_ALU_SHR  = 3'd1;
localparam [2:0] PE_ALU_AND  = 3'd2;
localparam [2:0] PE_ALU_OR   = 3'd3;
localparam [2:0] PE_ALU_XOR  = 3'd4;
localparam [2:0] PE_ALU_ADD  = 3'd5;
localparam [2:0] PE_ALU_SUB  = 3'd6;
localparam [2:0] PE_ALU_NOT  = 3'd7;

// JMP conditions in JMP[10:8].
localparam [2:0] PE_JMP_AL   = 3'd0;
localparam [2:0] PE_JMP_Z    = 3'd1;
localparam [2:0] PE_JMP_NZ   = 3'd2;
localparam [2:0] PE_JMP_PIN  = 3'd3;
localparam [2:0] PE_JMP_NPIN = 3'd4;
localparam [2:0] PE_JMP_TMO  = 3'd5;
localparam [2:0] PE_JMP_NTMO = 3'd6;
localparam [2:0] PE_JMP_TXNE = 3'd7;

// WAIT modes in WAIT[10:9].
localparam [1:0] PE_WAIT_LVL  = 2'd0;
localparam [1:0] PE_WAIT_RISE = 2'd1;
localparam [1:0] PE_WAIT_FALL = 2'd2;
localparam [1:0] PE_WAIT_EDGE = 2'd3;

// CRC sub-ops in CRC[10:9].
localparam [1:0] PE_CRC_INIT     = 2'd0;
localparam [1:0] PE_CRC_STEP_ACC = 2'd1;
localparam [1:0] PE_CRC_STEP_PIN = 2'd2;
localparam [1:0] PE_CRC_READ     = 2'd3;

// SYNC modes in SYNC[10:8].
localparam [2:0] PE_SYNC_RST  = 3'd0;
localparam [2:0] PE_SYNC_EDGE = 3'd1;
localparam [2:0] PE_SYNC_NRZI = 3'd2;
localparam [2:0] PE_SYNC_STUF = 3'd3;
localparam [2:0] PE_SYNC_MAN  = 3'd4;
localparam [2:0] PE_SYNC_MAJ  = 3'd5;

// GET selectors in GET[7:5].
localparam [2:0] PE_GET_STATUS = 3'd0;
localparam [2:0] PE_GET_TSL    = 3'd1;
localparam [2:0] PE_GET_TSH    = 3'd2;
localparam [2:0] PE_GET_CRC0   = 3'd3;
localparam [2:0] PE_GET_CRC1   = 3'd4;
localparam [2:0] PE_GET_CRC2   = 3'd5;
localparam [2:0] PE_GET_CRC3   = 3'd6;
localparam [2:0] PE_GET_FIFOST = 3'd7;

// CFG indices in CFG[10:8].
localparam [2:0] PE_CFG_SHIFTDIR = 3'd0;
localparam [2:0] PE_CFG_JMPPIN   = 3'd1;
localparam [2:0] PE_CFG_CUTTHRU  = 3'd2;

localparam [7:0]  PE_IMEM_DEPTH = 8'd255; // last valid address; depth = 256
localparam [2:0]  PE_FIFO_DEPTH = 3'd4;
