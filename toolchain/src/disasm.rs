//! Disassemble one 16-bit word into a stable mnemonic form.

#![forbid(unsafe_code)]

use crate::isa::*;

pub fn disasm(word: u16) -> String {
    let op = opcode(word);
    let rrr = ((word >> 8) & 7) as u8;
    let sss = ((word >> 5) & 7) as u8;
    let pin = ((word >> 9) & 3) as u8;
    let bit = ((word >> 8) & 1) as u8;
    let imm8 = (word & 0xFF) as u8;
    match op {
        OP_NOP => "nop".to_string(),
        OP_SET => format!("set p{pin}, {bit}"),
        OP_OUT => format!("out p{pin}, {}", dir(bit)),
        OP_OE => format!("oe p{pin}, {bit}"),
        OP_IN => format!("in p{pin}, {}", dir(bit)),
        OP_WAIT => dis_wait(word),
        OP_DELAY => dis_delay(word),
        OP_LDI => format!("ldi {}, {imm8}", reg_name(rrr)),
        OP_MOV => format!("mov {}, {}", reg_name(rrr), reg_name(sss)),
        OP_ALU => dis_alu(word),
        OP_JMP => format!("{} {imm8}", jmp_name(rrr)),
        OP_DJNZ => format!("djnz {}, {imm8}", reg_name(rrr)),
        OP_FIFO => {
            if (word & (1 << 10)) != 0 {
                "pull".to_string()
            } else {
                "push".to_string()
            }
        }
        OP_TRIG => dis_trig(word),
        OP_CRC => dis_crc(word),
        OP_TSCAP => "tscap".to_string(),
        OP_SYNC => dis_sync(word),
        OP_HALT => "halt".to_string(),
        OP_CFG => format!("cfg {rrr}, {imm8}"),
        OP_GET => format!("get {}, {}", reg_name(rrr), get_name(sss)),
        _ => format!("illegal 0x{word:04X}"),
    }
}

fn dir(bit: u8) -> &'static str {
    if bit == 0 {
        "lsb"
    } else {
        "msb"
    }
}

fn dis_wait(word: u16) -> String {
    let mode = ((word >> 9) & 3) as u8;
    let pin = ((word >> 7) & 3) as u8;
    let pol = ((word >> 6) & 1) as u8;
    match mode {
        0 => format!("wait pin p{pin}, {pol}"),
        1 => format!("wait rise p{pin}"),
        2 => format!("wait fall p{pin}"),
        _ => format!("wait edge p{pin}"),
    }
}

fn dis_delay(word: u16) -> String {
    if (word & (1 << 10)) != 0 {
        let pin = ((word >> 8) & 3) as u8;
        let val = ((word >> 7) & 1) as u8;
        let d = (word & 0x7F) as u8;
        format!("delayss p{pin}, {val}, {d}")
    } else {
        match (word >> 8) & 3 {
            0 => {
                let n = if (word & 0xFF) == 0 { 256 } else { word & 0xFF };
                format!("delay {n}")
            }
            1 => "delayx".to_string(),
            2 => "delayxy".to_string(),
            _ => format!("illegal 0x{word:04X}"),
        }
    }
}

fn dis_alu(word: u16) -> String {
    let op = ((word >> 8) & 7) as u8;
    let reg = ((word >> 5) & 7) as u8;
    let imm = (word & 0x1F) as u8;
    match op {
        0 => format!("shl {}, {imm}", reg_name(reg)),
        1 => format!("shr {}, {imm}", reg_name(reg)),
        2 => format!("and {}", reg_name(reg)),
        3 => format!("or {}", reg_name(reg)),
        4 => format!("xor {}", reg_name(reg)),
        5 => format!("add {}, {imm}", reg_name(reg)),
        6 => format!("sub {}, {imm}", reg_name(reg)),
        _ => format!("not {}", reg_name(reg)),
    }
}

fn jmp_name(cond: u8) -> &'static str {
    match cond {
        0 => "jmp",
        1 => "jz",
        2 => "jnz",
        3 => "jpin",
        4 => "jnpin",
        5 => "jtmo",
        6 => "jntmo",
        _ => "jtx",
    }
}

fn dis_trig(word: u16) -> String {
    let id = ((word >> 8) & 3) as u8;
    if (word & (1 << 10)) != 0 {
        format!("trigwait {id}")
    } else if (word & (1 << 7)) != 0 {
        format!("trigclr {id}")
    } else {
        format!("trigset {id}")
    }
}

fn dis_crc(word: u16) -> String {
    match (word >> 9) & 3 {
        0 => "crcinit".to_string(),
        1 => "crcstep".to_string(),
        2 => format!("crcsteppin p{}", (word >> 7) & 3),
        _ => "crcread".to_string(),
    }
}

fn dis_sync(word: u16) -> String {
    let pin = (word & 3) as u8;
    match (word >> 8) & 7 {
        0 => "sync rst".to_string(),
        1 => format!("sync edge p{pin}"),
        2 => format!("sync nrzi p{pin}"),
        3 => format!("sync stuff p{pin}"),
        4 => format!("sync man p{pin}"),
        _ => format!("sync maj p{pin}"),
    }
}

fn get_name(sel: u8) -> &'static str {
    match sel {
        0 => "status",
        1 => "tsl",
        2 => "tsh",
        3 => "crc0",
        4 => "crc1",
        5 => "crc2",
        6 => "crc3",
        _ => "fifo",
    }
}
