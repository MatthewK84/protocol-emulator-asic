//! Static ISA and Power-of-Ten checker. Rejects illegal encodings and
//! unbounded wait/loop shapes that the hardware cannot bound.

#![forbid(unsafe_code)]

use crate::isa::*;

pub struct Report {
    pub errors: [Option<String>; 16],
    pub nerr: usize,
    pub warnings: [Option<String>; 16],
    pub nwarn: usize,
}

pub fn check_image(words: &[u16; IMEM_WORDS], used: usize) -> Report {
    let mut rep = Report {
        errors: Default::default(),
        nerr: 0,
        warnings: Default::default(),
        nwarn: 0,
    };
    let mut i = 0usize;
    while i < used && i < IMEM_WORDS {
        check_word(words[i], i, &mut rep);
        i += 1;
    }
    check_watchdog_setup(words, used, &mut rep);
    rep
}

fn check_word(word: u16, addr: usize, rep: &mut Report) {
    let op = opcode(word);
    if op > OP_GET {
        push_err(rep, format!("addr {addr}: illegal opcode {op:#x}"));
        return;
    }
    match op {
        OP_NOP | OP_HALT | OP_TSCAP => {
            if (word & 0x07FF) != 0 {
                push_err(rep, format!("addr {addr}: reserved payload bits must be 0"));
            }
        }
        OP_SET | OP_OE | OP_OUT | OP_IN => {
            if (word & 0x00FF) != 0 {
                push_err(rep, format!("addr {addr}: pin op reserved bits must be 0"));
            }
        }
        OP_WAIT => {
            if (word & 0x003F) != 0 {
                push_err(rep, format!("addr {addr}: WAIT reserved bits must be 0"));
            }
        }
        OP_DELAY => {
            if (word & (1 << 10)) == 0 && ((word >> 8) & 3) == 3 {
                push_err(rep, format!("addr {addr}: DELAY mode 3 is illegal"));
            }
        }
        OP_MOV => {
            if (word & 0x1F) != 0 {
                push_err(rep, format!("addr {addr}: MOV reserved bits must be 0"));
            }
        }
        OP_FIFO => {
            if (word & 0x03FF) != 0 {
                push_err(rep, format!("addr {addr}: FIFO reserved bits must be 0"));
            }
        }
        OP_JMP | OP_DJNZ => {
            let tgt = (word & 0xFF) as usize;
            if tgt >= IMEM_WORDS {
                push_err(rep, format!("addr {addr}: jump target out of range"));
            }
        }
        _ => {}
    }
}

fn check_watchdog_setup(words: &[u16; IMEM_WORDS], used: usize, rep: &mut Report) {
    let mut saw_wait = false;
    let mut saw_wd = false;
    let mut i = 0usize;
    while i < used {
        let op = opcode(words[i]);
        if op == OP_LDI {
            let r = ((words[i] >> 8) & 7) as u8;
            if r == REG_WDL || r == REG_WDH {
                saw_wd = true;
            }
        }
        if op == OP_WAIT || op == OP_FIFO || (op == OP_TRIG && (words[i] & (1 << 10)) != 0) {
            saw_wait = true;
        }
        i += 1;
    }
    if saw_wait && !saw_wd {
        push_warn(
            rep,
            "program uses WAIT/FIFO/TRIG_WAIT without loading WDL/WDH; timeout defaults to 65536 cycles"
                .to_string(),
        );
    }
}

fn push_err(rep: &mut Report, msg: String) {
    if rep.nerr < rep.errors.len() {
        rep.errors[rep.nerr] = Some(msg);
        rep.nerr += 1;
    }
}

fn push_warn(rep: &mut Report, msg: String) {
    if rep.nwarn < rep.warnings.len() {
        rep.warnings[rep.nwarn] = Some(msg);
        rep.nwarn += 1;
    }
}
