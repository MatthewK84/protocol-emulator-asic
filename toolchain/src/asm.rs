//! Two-pass assembler. No heap growth beyond the input program and 256-word image.

#![forbid(unsafe_code)]

use crate::isa::*;

const MAX_LINES: usize = 1024;
const MAX_LABELS: usize = 128;

#[derive(Clone, Copy)]
struct Label {
    name: [u8; 24],
    len: usize,
    addr: u8,
}

pub struct Image {
    pub words: [u16; IMEM_WORDS],
    pub used: usize,
}

pub fn assemble(src: &str) -> Result<Image, String> {
    let mut labels = [Label {
        name: [0; 24],
        len: 0,
        addr: 0,
    }; MAX_LABELS];
    let mut nlab = 0usize;
    collect_labels(src, &mut labels, &mut nlab)?;
    emit(src, &labels, nlab)
}

fn collect_labels(
    src: &str,
    labels: &mut [Label; MAX_LABELS],
    nlab: &mut usize,
) -> Result<(), String> {
    let mut pc: u16 = 0;
    let mut lines = 0usize;
    for raw in src.lines() {
        lines += 1;
        if lines > MAX_LINES {
            return Err("program exceeds 1024 source lines".to_string());
        }
        let line = strip_comment(raw);
        if line.is_empty() {
            continue;
        }
        if let Some(rest) = line.strip_prefix(".org") {
            pc = parse_u16(rest.trim())?;
            if pc >= IMEM_WORDS as u16 {
                return Err(".org address out of range".to_string());
            }
            continue;
        }
        if let Some(name) = label_def(line) {
            if *nlab >= MAX_LABELS {
                return Err("too many labels".to_string());
            }
            labels[*nlab] = make_label(name, pc as u8)?;
            *nlab += 1;
            let after = line.split_once(':').map(|(_, r)| r.trim()).unwrap_or("");
            if after.is_empty() {
                continue;
            }
            pc = pc.saturating_add(1);
            continue;
        }
        pc = pc.saturating_add(1);
        if pc > IMEM_WORDS as u16 {
            return Err("program exceeds 256 instruction words".to_string());
        }
    }
    Ok(())
}

fn emit(src: &str, labels: &[Label; MAX_LABELS], nlab: usize) -> Result<Image, String> {
    let mut img = Image {
        words: [0; IMEM_WORDS],
        used: 0,
    };
    let mut pc: usize = 0;
    for raw in src.lines() {
        let mut line = strip_comment(raw);
        if line.is_empty() {
            continue;
        }
        if let Some(rest) = line.strip_prefix(".org") {
            pc = usize::from(parse_u16(rest.trim())?);
            continue;
        }
        if label_def(line).is_some() {
            line = line.split_once(':').map(|(_, r)| r.trim()).unwrap_or("");
            if line.is_empty() {
                continue;
            }
        }
        if pc >= IMEM_WORDS {
            return Err("instruction address overflow".to_string());
        }
        img.words[pc] = encode_line(line, labels, nlab)?;
        pc += 1;
        if pc > img.used {
            img.used = pc;
        }
    }
    Ok(img)
}

fn encode_line(line: &str, labels: &[Label; MAX_LABELS], nlab: usize) -> Result<u16, String> {
    let mut toks = line.split_whitespace();
    let mnem = toks
        .next()
        .ok_or_else(|| "empty instruction".to_string())?
        .to_ascii_lowercase();
    let a = toks.next();
    let b = toks.next();
    let c = toks.next();
    if toks.next().is_some() {
        return Err(format!("too many operands: {line}"));
    }
    match mnem.as_str() {
        "nop" => encode(OP_NOP, 0),
        "halt" => encode(OP_HALT, 0),
        "tscap" => encode(OP_TSCAP, 0),
        "set" => {
            let pin = parse_pin(need(a, "set pin")?)?;
            let val = parse_u8(need(b, "set val")?)?;
            if val > 1 {
                return Err("SET value must be 0 or 1".to_string());
            }
            encode(OP_SET, ((pin as u16) << 9) | ((val as u16) << 8))
        }
        "oe" => {
            let pin = parse_pin(need(a, "oe pin")?)?;
            let val = parse_u8(need(b, "oe val")?)?;
            if val > 1 {
                return Err("OE value must be 0 or 1".to_string());
            }
            encode(OP_OE, ((pin as u16) << 9) | ((val as u16) << 8))
        }
        "out" => {
            let pin = parse_pin(need(a, "out pin")?)?;
            let dir = parse_dir(b.unwrap_or("lsb"))?;
            encode(OP_OUT, ((pin as u16) << 9) | ((dir as u16) << 8))
        }
        "in" => {
            let pin = parse_pin(need(a, "in pin")?)?;
            let dir = parse_dir(b.unwrap_or("lsb"))?;
            encode(OP_IN, ((pin as u16) << 9) | ((dir as u16) << 8))
        }
        "wait" => encode_wait(a, b, c),
        "delay" => {
            let n = parse_u16(need(a, "delay count")?)?;
            if n == 0 || n > 256 {
                return Err("DELAY immediate must be 1..256".to_string());
            }
            let imm = if n == 256 { 0 } else { n as u8 };
            encode(OP_DELAY, imm as u16)
        }
        "delayx" => encode(OP_DELAY, 0x0100),
        "delayxy" => encode(OP_DELAY, 0x0200),
        "ldi" => {
            let r = parse_reg(need(a, "ldi reg")?)?;
            let imm = parse_u8(need(b, "ldi imm")?)?;
            encode(OP_LDI, ((r as u16) << 8) | imm as u16)
        }
        "mov" => {
            let d = parse_reg(need(a, "mov dst")?)?;
            let s = parse_reg(need(b, "mov src")?)?;
            encode(OP_MOV, ((d as u16) << 8) | ((s as u16) << 5))
        }
        "shl" | "shr" | "and" | "or" | "xor" | "add" | "sub" | "not" => encode_alu(&mnem, a, b),
        "jmp" => {
            let addr = resolve(need(a, "jmp addr")?, labels, nlab)?;
            encode(OP_JMP, addr as u16)
        }
        "jz" | "jnz" | "jpin" | "jnpin" | "jtmo" | "jntmo" | "jtx" => {
            let cond = match mnem.as_str() {
                "jz" => 1u16,
                "jnz" => 2,
                "jpin" => 3,
                "jnpin" => 4,
                "jtmo" => 5,
                "jntmo" => 6,
                _ => 7,
            };
            let addr = resolve(need(a, "jmp addr")?, labels, nlab)?;
            encode(OP_JMP, (cond << 8) | addr as u16)
        }
        "djnz" => {
            let r = parse_reg(need(a, "djnz reg")?)?;
            let addr = resolve(need(b, "djnz addr")?, labels, nlab)?;
            encode(OP_DJNZ, ((r as u16) << 8) | addr as u16)
        }
        "push" => encode(OP_FIFO, 0),
        "pull" => encode(OP_FIFO, 1 << 10),
        "trigset" => {
            let id = parse_u8(need(a, "trig id")?)?;
            if id > 3 {
                return Err("trigger id must be 0..3".to_string());
            }
            encode(OP_TRIG, (id as u16) << 8)
        }
        "trigclr" => {
            let id = parse_u8(need(a, "trig id")?)?;
            if id > 3 {
                return Err("trigger id must be 0..3".to_string());
            }
            encode(OP_TRIG, ((id as u16) << 8) | (1 << 7))
        }
        "trigwait" => {
            let id = parse_u8(need(a, "trig id")?)?;
            if id > 3 {
                return Err("trigger id must be 0..3".to_string());
            }
            encode(OP_TRIG, (1 << 10) | ((id as u16) << 8))
        }
        "crcinit" => encode(OP_CRC, 0),
        "crcstep" => encode(OP_CRC, 1 << 9),
        "crcsteppin" => {
            let pin = parse_pin(need(a, "crc pin")?)?;
            encode(OP_CRC, (2 << 9) | ((pin as u16) << 7))
        }
        "crcread" => encode(OP_CRC, 3 << 9),
        "sync" => encode_sync(a, b),
        "cfg" => {
            let idx = parse_u8(need(a, "cfg idx")?)?;
            let val = parse_u8(need(b, "cfg val")?)?;
            if idx > 7 {
                return Err("CFG index must be 0..7".to_string());
            }
            encode(OP_CFG, ((idx as u16) << 8) | val as u16)
        }
        "get" => {
            let d = parse_reg(need(a, "get dst")?)?;
            let sel = parse_get(need(b, "get sel")?)?;
            encode(OP_GET, ((d as u16) << 8) | ((sel as u16) << 5))
        }
        "word" => parse_u16(need(a, "word")?),
        _ => Err(format!("unknown mnemonic '{mnem}'")),
    }
}

fn encode_wait(a: Option<&str>, b: Option<&str>, c: Option<&str>) -> Result<u16, String> {
    let mode = need(a, "wait mode")?.to_ascii_lowercase();
    match mode.as_str() {
        "pin" => {
            let pin = parse_pin(need(b, "wait pin")?)?;
            let pol = parse_u8(need(c, "wait pol")?)?;
            if pol > 1 {
                return Err("WAIT polarity must be 0 or 1".to_string());
            }
            encode(OP_WAIT, ((pin as u16) << 7) | ((pol as u16) << 6))
        }
        "rise" => {
            let pin = parse_pin(need(b, "wait pin")?)?;
            encode(OP_WAIT, (1 << 9) | ((pin as u16) << 7))
        }
        "fall" => {
            let pin = parse_pin(need(b, "wait pin")?)?;
            encode(OP_WAIT, (2 << 9) | ((pin as u16) << 7))
        }
        "edge" => {
            let pin = parse_pin(need(b, "wait pin")?)?;
            encode(OP_WAIT, (3 << 9) | ((pin as u16) << 7))
        }
        _ => Err("WAIT mode must be pin|rise|fall|edge".to_string()),
    }
}

fn encode_alu(mnem: &str, a: Option<&str>, b: Option<&str>) -> Result<u16, String> {
    let op = match mnem {
        "shl" => 0u16,
        "shr" => 1,
        "and" => 2,
        "or" => 3,
        "xor" => 4,
        "add" => 5,
        "sub" => 6,
        _ => 7,
    };
    let reg = parse_reg(need(a, "alu reg")?)?;
    let imm = if mnem == "and" || mnem == "or" || mnem == "xor" || mnem == "not" {
        0
    } else {
        parse_u8(b.unwrap_or("1"))?
    };
    if op < 2 && !(1..=7).contains(&imm) {
        return Err("shift distance must be 1..7".to_string());
    }
    if imm > 31 {
        return Err("ALU immediate must be 0..31".to_string());
    }
    encode(OP_ALU, (op << 8) | ((reg as u16) << 5) | imm as u16)
}

fn encode_sync(a: Option<&str>, b: Option<&str>) -> Result<u16, String> {
    let mode = need(a, "sync mode")?.to_ascii_lowercase();
    let m = match mode.as_str() {
        "rst" => 0u16,
        "edge" => 1,
        "nrzi" => 2,
        "stuff" => 3,
        "man" => 4,
        "maj" => 5,
        _ => return Err("SYNC mode must be rst|edge|nrzi|stuff|man|maj".to_string()),
    };
    let pin = if let Some(p) = b { parse_pin(p)? } else { 0 };
    encode(OP_SYNC, (m << 8) | pin as u16)
}

fn parse_dir(tok: &str) -> Result<u8, String> {
    match tok
        .trim()
        .trim_end_matches(',')
        .to_ascii_lowercase()
        .as_str()
    {
        "lsb" | "0" => Ok(0),
        "msb" | "1" => Ok(1),
        _ => Err(format!("direction must be lsb or msb, got '{tok}'")),
    }
}

fn parse_get(tok: &str) -> Result<u8, String> {
    match tok
        .trim()
        .trim_end_matches(',')
        .to_ascii_lowercase()
        .as_str()
    {
        "status" => Ok(0),
        "tsl" => Ok(1),
        "tsh" => Ok(2),
        "crc0" => Ok(3),
        "crc1" => Ok(4),
        "crc2" => Ok(5),
        "crc3" => Ok(6),
        "fifo" => Ok(7),
        _ => Err(format!("unknown GET selector '{tok}'")),
    }
}

fn resolve(tok: &str, labels: &[Label; MAX_LABELS], nlab: usize) -> Result<u8, String> {
    let t = tok.trim().trim_end_matches(',');
    if t.chars()
        .next()
        .map(|c| c.is_ascii_digit())
        .unwrap_or(false)
        || t.starts_with("0x")
    {
        let v = parse_u16(t)?;
        if v > 255 {
            return Err("address out of range".to_string());
        }
        return Ok(v as u8);
    }
    let mut i = 0usize;
    while i < nlab {
        if label_eq(&labels[i], t) {
            return Ok(labels[i].addr);
        }
        i += 1;
    }
    Err(format!("undefined label '{t}'"))
}

fn need<'a>(v: Option<&'a str>, what: &str) -> Result<&'a str, String> {
    v.ok_or_else(|| format!("missing operand ({what})"))
}

fn strip_comment(line: &str) -> &str {
    let cut = line.split(';').next().unwrap_or("");
    cut.trim()
}

fn label_def(line: &str) -> Option<&str> {
    line.split_once(':')
        .map(|(n, _)| n.trim())
        .filter(|n| !n.is_empty())
}

fn make_label(name: &str, addr: u8) -> Result<Label, String> {
    if name.len() > 24 {
        return Err("label longer than 24 characters".to_string());
    }
    let mut lab = Label {
        name: [0; 24],
        len: name.len(),
        addr,
    };
    let bytes = name.as_bytes();
    let mut i = 0usize;
    while i < name.len() {
        lab.name[i] = bytes[i].to_ascii_lowercase();
        i += 1;
    }
    Ok(lab)
}

fn label_eq(lab: &Label, name: &str) -> bool {
    if lab.len != name.len() {
        return false;
    }
    let bytes = name.as_bytes();
    let mut i = 0usize;
    while i < lab.len {
        if lab.name[i] != bytes[i].to_ascii_lowercase() {
            return false;
        }
        i += 1;
    }
    true
}
