//! Bit-exact 16-bit ISA shared with src/pe_isa.vh.

#![forbid(unsafe_code)]

pub const OP_NOP: u8 = 0x00;
pub const OP_SET: u8 = 0x01;
pub const OP_OUT: u8 = 0x02;
pub const OP_OE: u8 = 0x03;
pub const OP_IN: u8 = 0x04;
pub const OP_WAIT: u8 = 0x05;
pub const OP_DELAY: u8 = 0x06;
pub const OP_LDI: u8 = 0x07;
pub const OP_MOV: u8 = 0x08;
pub const OP_ALU: u8 = 0x09;
pub const OP_JMP: u8 = 0x0A;
pub const OP_DJNZ: u8 = 0x0B;
pub const OP_FIFO: u8 = 0x0C;
pub const OP_TRIG: u8 = 0x0D;
pub const OP_CRC: u8 = 0x0E;
pub const OP_TSCAP: u8 = 0x0F;
pub const OP_SYNC: u8 = 0x10;
pub const OP_HALT: u8 = 0x11;
pub const OP_CFG: u8 = 0x12;
pub const OP_GET: u8 = 0x13;

pub const REG_ACC: u8 = 0;
pub const REG_X: u8 = 1;
pub const REG_Y: u8 = 2;
pub const REG_OSR: u8 = 3;
pub const REG_ISR: u8 = 4;
pub const REG_CNT: u8 = 5;
pub const REG_WDL: u8 = 6;
pub const REG_WDH: u8 = 7;

pub const IMEM_WORDS: usize = 256;
pub const FIFO_DEPTH: usize = 4;
pub const ID_MAGIC: u16 = 0xD2C2;

pub fn opcode(word: u16) -> u8 {
    ((word >> 11) & 0x1F) as u8
}

pub fn encode(op: u8, payload: u16) -> Result<u16, String> {
    if op > 0x13 {
        return Err(format!("opcode {op:#x} is outside the legal ISA"));
    }
    if payload > 0x07FF {
        return Err("payload exceeds 11 bits".to_string());
    }
    Ok(((op as u16) << 11) | payload)
}

pub fn parse_reg(name: &str) -> Result<u8, String> {
    match name
        .trim()
        .trim_end_matches(',')
        .to_ascii_lowercase()
        .as_str()
    {
        "acc" => Ok(REG_ACC),
        "x" => Ok(REG_X),
        "y" => Ok(REG_Y),
        "osr" => Ok(REG_OSR),
        "isr" => Ok(REG_ISR),
        "cnt" => Ok(REG_CNT),
        "wdl" => Ok(REG_WDL),
        "wdh" => Ok(REG_WDH),
        _ => Err(format!("unknown register '{name}'")),
    }
}

pub fn reg_name(idx: u8) -> &'static str {
    match idx {
        0 => "acc",
        1 => "x",
        2 => "y",
        3 => "osr",
        4 => "isr",
        5 => "cnt",
        6 => "wdl",
        7 => "wdh",
        _ => "?",
    }
}

pub fn parse_pin(tok: &str) -> Result<u8, String> {
    let t = tok.trim().trim_end_matches(',').to_ascii_lowercase();
    let digits = t.strip_prefix('p').unwrap_or(&t);
    let v: u8 = digits.parse().map_err(|_| format!("invalid pin '{tok}'"))?;
    if v > 3 {
        return Err(format!("pin {v} is outside 0..3"));
    }
    Ok(v)
}

pub fn parse_u8(tok: &str) -> Result<u8, String> {
    let t = tok.trim().trim_end_matches(',');
    if let Some(hex) = t.strip_prefix("0x").or_else(|| t.strip_prefix("0X")) {
        u8::from_str_radix(hex, 16).map_err(|_| format!("invalid immediate '{tok}'"))
    } else {
        t.parse::<u8>()
            .map_err(|_| format!("invalid immediate '{tok}'"))
    }
}

pub fn parse_u16(tok: &str) -> Result<u16, String> {
    let t = tok.trim().trim_end_matches(',');
    if let Some(hex) = t.strip_prefix("0x").or_else(|| t.strip_prefix("0X")) {
        u16::from_str_radix(hex, 16).map_err(|_| format!("invalid immediate '{tok}'"))
    } else {
        t.parse::<u16>()
            .map_err(|_| format!("invalid immediate '{tok}'"))
    }
}
