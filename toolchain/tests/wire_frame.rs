use pe_toolchain::asm::assemble;
use pe_toolchain::check::check_image;
use pe_toolchain::disasm::disasm;
use pe_toolchain::hex::read_hex;
use pe_toolchain::isa::IMEM_WORDS;
use pe_toolchain::sim::Machine;
use std::path::PathBuf;

fn programs_dir() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../programs")
}

fn load_src(name: &str) -> String {
    std::fs::read_to_string(programs_dir().join(name)).expect("read program")
}

fn lane_words(words: &[u16; IMEM_WORDS], start: usize, end: usize) -> usize {
    let mut last = start;
    let mut i = start;
    while i < end {
        if words[i] != 0 {
            last = i;
        }
        i += 1;
    }
    last - start + 1
}

#[test]
fn wire_frame_assembles_and_round_trips() {
    let src = load_src("wire_frame.s");
    let img = assemble(&src).expect("assemble wire_frame.s");
    let rep = check_image(&img.words, img.used);
    assert_eq!(rep.nerr, 0);
    assert!(img.used <= 256);
    assert!(lane_words(&img.words, 0, 128) <= 128);
    assert!(lane_words(&img.words, 128, 256) <= 128);

    let tx = assemble(&load_src("wire_frame_tx.s")).expect("assemble wire_frame_tx.s");
    assert!(tx.used <= 256);
    assert_eq!(check_image(&tx.words, tx.used).nerr, 0);

    let hex = read_hex(&programs_dir().join("wire_frame.hex")).expect("hex");
    let tx_hex = read_hex(&programs_dir().join("wire_frame_tx.hex")).expect("tx hex");
    let mut i = 0usize;
    while i < 128 {
        assert_eq!(hex[i], tx.words[i]);
        assert_eq!(tx_hex[i], tx.words[i]);
        i += 1;
    }
    i = 0;
    while i < img.used {
        assert_eq!(hex[i], img.words[i]);
        let text = disasm(img.words[i]);
        assert!(!text.is_empty());
        i += 1;
    }
}

fn crc8_step(crc: u8, bit: u8) -> u8 {
    let msb = (crc >> 7) & 1;
    let mut n = crc << 1;
    if (msb ^ bit) != 0 {
        n ^= 0x05;
    }
    n
}

fn crc8_bytes(data: &[u8]) -> u8 {
    let mut crc = 0xFFu8;
    let mut i = 0usize;
    while i < data.len() {
        let mut b = data[i];
        let mut k = 0u8;
        while k < 8 {
            crc = crc8_step(crc, b & 1);
            b >>= 1;
            k += 1;
        }
        i += 1;
    }
    crc
}

fn accept_frame(kind: u8, len: u8, payload: &[u8], crc: u8) -> bool {
    if kind != 0xA1 || len > 4 || payload.len() != len as usize {
        return false;
    }
    let mut body = [0u8; 6];
    body[0] = kind;
    body[1] = len;
    let mut i = 0usize;
    while i < payload.len() {
        body[2 + i] = payload[i];
        i += 1;
    }
    crc8_bytes(&body[..2 + payload.len()]) == crc
}

#[test]
fn wire_frame_crc_and_bounds() {
    assert_eq!(crc8_bytes(&[0xA1, 0x00]), 0xC1);
    assert!(accept_frame(0xA1, 0, &[], 0xC1));
    assert!(!accept_frame(0xA1, 0, &[], 0xC0));
    assert!(!accept_frame(0xA1, 5, &[], 0x00));
    assert!(!accept_frame(0x00, 0, &[], 0xC1));
}

fn drive_loopback(m: &mut Machine) {
    let bit = if (m.lane[0].pin_oe & 1) != 0 {
        m.lane[0].pin_out & 1
    } else {
        1
    };
    if bit != 0 {
        m.pin_in[1] |= 1;
    } else {
        m.pin_in[1] &= !1;
    }
}

#[test]
fn wire_frame_sim_loopback_halts_without_hang() {
    let img = assemble(&load_src("wire_frame.s")).expect("assemble");
    let mut m = Machine::new(img.words);
    m.crc_cfg[0].width = 8;
    m.crc_cfg[1].width = 8;
    m.pin_in[1] = 1;
    m.start(0b11);

    let mut ntrig = 0usize;
    let mut prev_trig = 0u8;
    let mut cycles = 0u32;
    let mut tx_fell = false;
    while cycles < 20000 {
        drive_loopback(&mut m);
        if (m.lane[0].pin_out & 1) == 0 {
            tx_fell = true;
        }
        m.step();
        cycles += 1;
        if m.trig != prev_trig {
            ntrig += 1;
        }
        prev_trig = m.trig;
        if m.lane[0].halted && m.lane[1].halted && cycles > 8 {
            break;
        }
    }
    assert!(tx_fell, "TX never drove the preamble");
    assert!(m.lane[0].halted, "TX hung");
    assert!(m.lane[1].halted, "RX hung");
    assert!(ntrig >= 2, "expected trigger activity, got {ntrig}");
    assert!(cycles < 20000, "simulation exceeded cycle bound");
}
