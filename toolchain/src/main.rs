#![forbid(unsafe_code)]

use pe_toolchain::asm::assemble;
use pe_toolchain::check::check_image;
use pe_toolchain::cosim::replay;
use pe_toolchain::coverage::Coverage;
use pe_toolchain::disasm::disasm;
use pe_toolchain::hex::{dump_stdout, read_hex, read_images, write_hex};
use pe_toolchain::isa::IMEM_WORDS;
use pe_toolchain::sim::Machine;
use std::env;
use std::fs;
use std::io::BufReader;
use std::path::Path;
use std::process;

fn main() {
    let mut args = env::args();
    let _prog = args.next();
    let cmd = match args.next() {
        Some(c) => c,
        None => {
            eprintln!("usage: pe-toolchain <assemble|disasm|check|sim|cosim> ...");
            process::exit(2);
        }
    };
    let rc = match cmd.as_str() {
        "assemble" => cmd_assemble(args.next(), args.next(), args.next()),
        "disasm" => cmd_disasm(args.next()),
        "check" => cmd_check(args.next()),
        "sim" => cmd_sim(args.next(), args.next()),
        "cosim" => cmd_cosim(args.next(), args.next(), args.next()),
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

fn cmd_cosim(images: Option<String>, trace: Option<String>, flag: Option<String>) -> i32 {
    let (images, trace) = match (images, trace) {
        (Some(i), Some(t)) => (i, t),
        _ => {
            eprintln!("cosim <images.hex> <rtl.trace> [--coverage]");
            return 2;
        }
    };
    let want_coverage = flag.as_deref() == Some("--coverage");
    match run_cosim(&images, &trace, want_coverage) {
        Ok(rc) => rc,
        Err(e) => {
            eprintln!("cosim: {e}");
            1
        }
    }
}

fn run_cosim(images: &str, trace: &str, want_coverage: bool) -> Result<i32, String> {
    let images = read_images(Path::new(images))?;
    let file = fs::File::open(trace).map_err(|e| format!("open {trace}: {e}"))?;
    let mut cov = Coverage::new();
    let res = replay(BufReader::new(file), &images, &mut cov)?;
    if let Some(m) = res.mismatch {
        println!(
            "MISMATCH cycle={} case={} signal={} rtl=0x{:x} model=0x{:x} instr0=0x{:04x} instr1=0x{:04x}",
            m.line, m.case, m.signal, m.rtl, m.model, m.instr[0], m.instr[1]
        );
        return Ok(1);
    }
    println!("MODEL_MATCH cycles={}", res.cycles);
    if want_coverage {
        let missing = cov.report();
        println!("COVERAGE_MISSING {missing}");
        return Ok(if missing == 0 { 0 } else { 3 });
    }
    Ok(0)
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
