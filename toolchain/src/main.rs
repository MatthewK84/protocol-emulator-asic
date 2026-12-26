#![forbid(unsafe_code)]

use pe_toolchain::asm::assemble;
use pe_toolchain::check::check_image;
use pe_toolchain::disasm::disasm;
use pe_toolchain::hex::{dump_stdout, read_hex, write_hex};
use pe_toolchain::isa::IMEM_WORDS;
use pe_toolchain::sim::Machine;
use std::env;
use std::fs;
use std::path::Path;
use std::process;

fn main() {
    let mut args = env::args();
    let _prog = args.next();
    let cmd = match args.next() {
        Some(c) => c,
        None => {
            eprintln!("usage: pe-toolchain <assemble|disasm|check|sim> ...");
            process::exit(2);
        }
    };
    let rc = match cmd.as_str() {
        "assemble" => cmd_assemble(args.next(), args.next(), args.next()),
        "disasm" => cmd_disasm(args.next()),
        "check" => cmd_check(args.next()),
        "sim" => cmd_sim(args.next(), args.next()),
        "sim-trace" => cmd_sim_trace(
            args.next(),
            args.next(),
            args.next(),
            args.next(),
            args.next(),
            args.next(),
        ),
        _ => {
            eprintln!("unknown command '{cmd}'");
            2
        }
    };
    process::exit(rc);
}

fn cmd_assemble(src: Option<String>, flag: Option<String>, out: Option<String>) -> i32 {
    let src = match src {
        Some(s) => s,
        None => {
            eprintln!("assemble <file.s> [-o out.hex]");
            return 2;
        }
    };
    let text = match fs::read_to_string(&src) {
        Ok(t) => t,
        Err(e) => {
            eprintln!("read {src}: {e}");
            return 1;
        }
    };
    let img = match assemble(&text) {
        Ok(i) => i,
        Err(e) => {
            eprintln!("assemble error: {e}");
            return 1;
        }
    };
    let report = check_image(&img.words, img.used);
    if report.nerr != 0 {
        print_report(&report);
        return 1;
    }
    if flag.as_deref() == Some("-o") {
        if let Some(path) = out {
            if let Err(e) = write_hex(Path::new(&path), &img.words) {
                eprintln!("write {path}: {e}");
                return 1;
            }
            return 0;
        }
    }
    if dump_stdout(&img.words, img.used).is_err() {
        return 1;
    }
    0
}

fn cmd_disasm(path: Option<String>) -> i32 {
    let path = match path {
        Some(p) => p,
        None => {
            eprintln!("disasm <file.hex>");
            return 2;
        }
    };
    let words = match read_hex(Path::new(&path)) {
        Ok(w) => w,
        Err(e) => {
            eprintln!("{e}");
            return 1;
        }
    };
    let mut i = 0usize;
    while i < IMEM_WORDS {
        if words[i] != 0 || i == 0 {
            println!("{i:03}: {:04X}  {}", words[i], disasm(words[i]));
        }
        i += 1;
    }
    0
}

fn cmd_check(path: Option<String>) -> i32 {
    let path = match path {
        Some(p) => p,
        None => {
            eprintln!("check <file.s|file.hex>");
            return 2;
        }
    };
    let (words, used) = if path.ends_with(".hex") {
        match read_hex(Path::new(&path)) {
            Ok(w) => (w, IMEM_WORDS),
            Err(e) => {
                eprintln!("{e}");
                return 1;
            }
        }
    } else {
        let text = match fs::read_to_string(&path) {
            Ok(t) => t,
            Err(e) => {
                eprintln!("{e}");
                return 1;
            }
        };
        match assemble(&text) {
            Ok(img) => (img.words, img.used),
            Err(e) => {
                eprintln!("{e}");
                return 1;
            }
        }
    };
    let report = check_image(&words, used);
    print_report(&report);
    if report.nerr == 0 {
        0
    } else {
        1
    }
}

fn cmd_sim(path: Option<String>, cycles: Option<String>) -> i32 {
    let path = match path {
        Some(p) => p,
        None => {
            eprintln!("sim <file.hex> [cycles]");
            return 2;
        }
    };
    let n: u32 = cycles.and_then(|s| s.parse().ok()).unwrap_or(256);
    let words = match read_hex(Path::new(&path)) {
        Ok(w) => w,
        Err(e) => {
            eprintln!("{e}");
            return 1;
        }
    };
    let mut m = Machine::new(words);
    m.start(0b01);
    match m.run(n) {
        Ok(ran) => {
            println!(
                "ran {ran} cycles pc0={} halted0={} acc0={}",
                m.lane[0].pc, m.lane[0].halted, m.lane[0].regs[0]
            );
            0
        }
        Err(e) => {
            eprintln!("{e}");
            1
        }
    }
}

fn parse_u8_arg(v: Option<String>, default: u8) -> u8 {
    v.and_then(|s| s.parse().ok()).unwrap_or(default)
}

fn trace_setup(words: [u16; IMEM_WORDS], mask: u8, tx0: i32, crc8: u8) -> Result<Machine, i32> {
    let mut m = Machine::new(words);
    if crc8 != 0 {
        m.set_crc_width(8);
    }
    if tx0 >= 0 && m.push_tx(0, tx0 as u8).is_err() {
        eprintln!("tx push failed");
        return Err(1);
    }
    m.start(mask);
    Ok(m)
}

fn trace_step(m: &mut Machine, uio: u8) {
    m.set_uio(uio);
    m.step();
    println!(
        "{:02x} {:02x} {:016x} {:016x} {} {} {} {} {:08x} {:08x}",
        m.lane[0].pc,
        m.lane[1].pc,
        m.pack_regs(0),
        m.pack_regs(1),
        m.tx_len[0],
        m.tx_len[1],
        m.rx_len[0],
        m.rx_len[1],
        m.lane[0].crc,
        m.lane[1].crc
    );
}

fn cmd_sim_trace(
    path: Option<String>,
    pins: Option<String>,
    cycles: Option<String>,
    mask: Option<String>,
    tx0: Option<String>,
    crc8: Option<String>,
) -> i32 {
    let path = match path {
        Some(p) => p,
        None => {
            eprintln!("sim-trace <file.hex> <pins.txt> <cycles> <mask> <tx0> <crc8>");
            return 2;
        }
    };
    let pins = pins.unwrap_or_default();
    let n: u32 = cycles.and_then(|s| s.parse().ok()).unwrap_or(0);
    let words = match read_hex(Path::new(&path)) {
        Ok(w) => w,
        Err(e) => {
            eprintln!("{e}");
            return 1;
        }
    };
    let pin_txt = match fs::read_to_string(&pins) {
        Ok(t) => t,
        Err(e) => {
            eprintln!("read {pins}: {e}");
            return 1;
        }
    };
    let tx0: i32 = tx0.and_then(|s| s.parse().ok()).unwrap_or(-1);
    let mut m = match trace_setup(words, parse_u8_arg(mask, 1), tx0, parse_u8_arg(crc8, 0)) {
        Ok(v) => v,
        Err(rc) => return rc,
    };
    let mut i = 0u32;
    let mut lines = pin_txt.lines();
    while i < n {
        let uio = match lines.next() {
            Some(t) => u8::from_str_radix(t.trim(), 16).unwrap_or(0),
            None => 0,
        };
        trace_step(&mut m, uio);
        i += 1;
    }
    0
}

fn print_report(report: &pe_toolchain::check::Report) {
    let mut i = 0usize;
    while i < report.nerr {
        if let Some(msg) = &report.errors[i] {
            eprintln!("error: {msg}");
        }
        i += 1;
    }
    i = 0;
    while i < report.nwarn {
        if let Some(msg) = &report.warnings[i] {
            eprintln!("warning: {msg}");
        }
        i += 1;
    }
}
