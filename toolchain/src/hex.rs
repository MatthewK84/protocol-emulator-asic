//! Hex image I/O: one 16-bit word per line, 256 lines.

#![forbid(unsafe_code)]

use crate::isa::IMEM_WORDS;
use std::fs;
use std::io::{self, Write};
use std::path::Path;

pub fn write_hex(path: &Path, words: &[u16; IMEM_WORDS]) -> io::Result<()> {
    let mut out = String::new();
    let mut i = 0usize;
    while i < IMEM_WORDS {
        out.push_str(&format!("{:04X}\n", words[i]));
        i += 1;
    }
    fs::write(path, out)
}

pub fn read_hex(path: &Path) -> Result<[u16; IMEM_WORDS], String> {
    let text = fs::read_to_string(path).map_err(|e| e.to_string())?;
    parse_hex(&text)
}

pub fn parse_hex(text: &str) -> Result<[u16; IMEM_WORDS], String> {
    let mut words = [0u16; IMEM_WORDS];
    let mut i = 0usize;
    for line in text.lines() {
        let t = line.trim();
        if t.is_empty() {
            continue;
        }
        if i >= IMEM_WORDS {
            return Err("hex image longer than 256 words".to_string());
        }
        words[i] = u16::from_str_radix(t, 16).map_err(|_| format!("bad hex word '{t}'"))?;
        i += 1;
    }
    if i == 0 {
        return Err("empty hex image".to_string());
    }
    Ok(words)
}

pub fn dump_stdout(words: &[u16; IMEM_WORDS], used: usize) -> io::Result<()> {
    let mut stdout = io::stdout();
    let mut i = 0usize;
    let n = if used == 0 { IMEM_WORDS } else { used };
    while i < n {
        writeln!(stdout, "{:04X}", words[i])?;
        i += 1;
    }
    Ok(())
}

/// Read a file of one or more consecutive 256-word images.
pub fn read_images(path: &Path) -> Result<Vec<[u16; IMEM_WORDS]>, String> {
    let text = fs::read_to_string(path).map_err(|e| format!("read {}: {e}", path.display()))?;
    let words: Result<Vec<u16>, String> = text
        .split_whitespace()
        .map(|t| u16::from_str_radix(t, 16).map_err(|_| format!("bad hex word '{t}'")))
        .collect();
    let words = words?;
    if words.is_empty() || words.len() % IMEM_WORDS != 0 {
        return Err(format!(
            "{} words is not whole 256-word images",
            words.len()
        ));
    }
    Ok(words
        .chunks(IMEM_WORDS)
        .map(|c| std::array::from_fn(|i| c[i]))
        .collect())
}
