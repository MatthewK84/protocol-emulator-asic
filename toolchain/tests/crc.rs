//! Golden CRC vectors through `programs/crc_stream.s` on the cycle-exact model.

use pe_toolchain::hex::read_hex;
use pe_toolchain::sim::Machine;
use std::path::Path;

struct Code {
    name: &'static str,
    width: u32,
    /// Generator without the top bit, most significant power first.
    poly: u32,
    init: u32,
    xorout: u32,
    reflected: bool,
    /// Published CRC of the ASCII string "123456789".
    check: u32,
    /// Published remainder left by any good frame, in register bit order.
    residue: u32,
}

const CODES: [Code; 5] = [
    Code {
        name: "CRC-5/USB",
        width: 5,
        poly: 0x05,
        init: 0x1F,
        xorout: 0x1F,
        reflected: true,
        check: 0x19,
        residue: 0x06,
    },
    Code {
        name: "CRC-15/CAN",
        width: 15,
        poly: 0x4599,
        init: 0,
        xorout: 0,
        reflected: false,
        check: 0x059E,
        residue: 0,
    },
    Code {
        name: "CRC-16/USB",
        width: 16,
        poly: 0x8005,
        init: 0xFFFF,
        xorout: 0xFFFF,
        reflected: true,
        check: 0xB4C8,
        residue: 0xB001,
    },
    Code {
        name: "CRC-16/IBM-3740 (CCITT)",
        width: 16,
        poly: 0x1021,
        init: 0xFFFF,
        xorout: 0,
        reflected: false,
        check: 0x29B1,
        residue: 0,
    },
    Code {
        name: "CRC-32/Ethernet",
        width: 32,
        poly: 0x04C1_1DB7,
        init: 0xFFFF_FFFF,
        xorout: 0xFFFF_FFFF,
        reflected: true,
        check: 0xCBF4_3926,
        residue: 0xDEBB_20E3,
    },
];

const BIT: u64 = 20;

fn mirror(v: u32, width: u32) -> u32 {
    v.reverse_bits() >> (32 - width)
}

fn configure(m: &mut Machine, c: &Code) {
    let poly = if c.reflected {
        mirror(c.poly, c.width)
    } else {
        c.poly
    };
    let mut lane = 0usize;
    while lane < 2 {
        let cfg = &mut m.crc_cfg[lane];
        cfg.poly = poly;
        cfg.init = c.init;
        cfg.width = c.width as u8;
        cfg.refin = c.reflected;
        // The engine sends bit 0 first; unreflected codes go out top bit first.
        cfg.refout = !c.reflected;
        cfg.xor = if lane == 0 { c.xorout } else { c.residue };
        lane += 1;
    }
}

struct Frame {
    bits: Vec<bool>,
    /// Clocks between consecutive bit cells, taken from the frame envelope.
    clocks: u64,
    verdict: [u8; 3],
    verdict_delay: u64,
}

/// Loop lane 0 back to lane 1, flipping wire bit `flip` if given.
fn run(c: &Code, payload: &[u8], nbits: usize, flip: Option<usize>) -> Frame {
    let hex = Path::new(env!("CARGO_MANIFEST_DIR")).join("../programs/crc_stream.hex");
    let mut m = Machine::new(read_hex(&hex).expect("image"));
    configure(&mut m, c);
    let mut fifo = vec![nbits as u8, c.width as u8];
    fifo.extend(
        payload
            .iter()
            .map(|b| if c.reflected { *b } else { b.reverse_bits() }),
    );
    let mut fifo = fifo.into_iter().peekable();
    m.start(3);
    let total = nbits + c.width as usize;
    let (mut bits, mut rise, mut fall, mut done) = (Vec::new(), 0u64, 0u64, 0u64);
    let mut now = 0u64;
    while now < 20_000 && !(m.lane[0].halted && m.lane[1].halted) {
        if m.tx[0].len < 4 {
            if let Some(b) = fifo.next() {
                m.push_tx(0, b).expect("FIFO has room");
            }
        }
        let out = m.lane[0].pin_out;
        let frame = out & 2 != 0;
        if frame && rise == 0 {
            rise = now;
        }
        if !frame && rise != 0 && fall == 0 {
            fall = now;
        }
        if done == 0 && m.lane[1].pin_out & 0xC != 0 {
            done = now;
        }
        // The data edge is two clocks after the frame rises.
        let cell = now.wrapping_sub(rise + 2) / BIT;
        let corrupt = frame && flip == Some(cell as usize) && now >= rise + 2;
        if frame && now >= rise + 2 && (now - rise - 2) % BIT == BIT / 2 {
            bits.push(out & 1 != 0);
        }
        let wire = (out & 3) ^ corrupt as u8;
        m.set_uio(wire << 4);
        m.step();
        now += 1;
    }
    assert_eq!(bits.len(), total, "{}", c.name);
    let verdict = [m.pop_rx(1), m.pop_rx(1), m.pop_rx(1)].map(|b| b.expect("report"));
    Frame {
        bits,
        clocks: fall - rise,
        verdict,
        verdict_delay: done - fall,
    }
}

fn sent_crc(c: &Code, bits: &[bool]) -> u32 {
    let v = bits
        .iter()
        .enumerate()
        .fold(0, |a, (i, b)| a | (*b as u32) << i);
    if c.reflected {
        v
    } else {
        mirror(v, c.width)
    }
}

#[test]
fn published_check_values_are_sent_and_accepted() {
    for c in CODES.iter() {
        let f = run(c, b"123456789", 72, None);
        assert_eq!(sent_crc(c, &f.bits[72..]), c.check, "{}", c.name);
        assert_eq!(f.verdict[0], 0, "{} rejected a good frame", c.name);
        assert_eq!(f.clocks, (72 + c.width as u64) * BIT + 2, "{}", c.name);
    }
}

#[test]
fn usb_token_vectors() {
    // 11-bit token field and the two bytes that carry it with its CRC-5. `00 10` is
    // address 0 endpoint 0 (every enumeration), `01 E8` is start of frame 1.
    let table = [(0u16, 0x1000u16), (0x001, 0xE801)];
    let mut i = 0usize;
    while i < table.len() {
        let (token, packet) = table[i];
        let f = run(&CODES[0], &token.to_le_bytes(), 11, None);
        let crc = sent_crc(&CODES[0], &f.bits[11..]);
        assert_eq!(token | (crc as u16) << 11, packet, "token {token:#x}");
        assert_eq!(f.verdict[0], 0);
        i += 1;
    }
}

#[test]
fn every_single_bit_flip_is_rejected_at_the_same_latency() {
    for c in CODES.iter() {
        let good = run(c, b"Z7", 16, None);
        assert_eq!(good.verdict[0], 0, "{}", c.name);
        let mut k = 0usize;
        while k < 16 + c.width as usize {
            let bad = run(c, b"Z7", 16, Some(k));
            assert_eq!(bad.verdict[0], 1, "{} missed a flip of bit {k}", c.name);
            assert_eq!(bad.verdict_delay, good.verdict_delay, "{} bit {k}", c.name);
            assert_eq!(bad.verdict[1..], good.verdict[1..], "{} stamp {k}", c.name);
            k += 1;
        }
    }
}
