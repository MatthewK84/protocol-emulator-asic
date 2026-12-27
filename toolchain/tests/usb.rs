//! `programs/usb_ls.s` against an independent model of the USB 2.0 wire format.

mod common;

use common::{drive, load, reflected_crc, Capture};
use pe_toolchain::sim::Machine;

const BIT: usize = 40;
const SETUP: u8 = 0x2D;
const IN: u8 = 0x69;
const OUT: u8 = 0xE1;
const DATA0: u8 = 0xC3;
const DATA1: u8 = 0x4B;
const ACK: u8 = 0xD2;
const NAK: u8 = 0x5A;

/// Line states per bit time: b'J', b'K', or b'0' for SE0.
fn encode(packet: &[u8]) -> Vec<u8> {
    let mut line = Vec::new();
    let (mut level, mut ones) = (b'J', 0u32);
    let sync = [0x80u8];
    let mut emit = |bit: bool, line: &mut Vec<u8>| {
        if !bit {
            level = if level == b'J' { b'K' } else { b'J' };
        }
        line.push(level);
    };
    for byte in sync.iter().chain(packet) {
        for i in 0..8 {
            let bit = (byte >> i) & 1 != 0;
            emit(bit, &mut line);
            ones = if bit { ones + 1 } else { 0 };
            if ones == 6 {
                emit(false, &mut line);
                ones = 0;
            }
        }
    }
    line.extend(b"00J");
    line
}

/// Bitwise CRC-16/USB over a data payload, low byte first on the wire.
fn crc16(data: &[u8]) -> [u8; 2] {
    let mut crc = 0xFFFFu16;
    for byte in data {
        crc ^= *byte as u16;
        for _ in 0..8 {
            crc = (crc >> 1) ^ (0xA001 * (crc & 1));
        }
    }
    (!crc).to_le_bytes()
}

fn line(pins: u8) -> u8 {
    match pins & 3 {
        0 => b'0',
        1 => b'K',
        2 => b'J',
        _ => b'X',
    }
}

/// Sample the bus in the middle of every bit from the first K on.
fn sampled(c: &Capture, bits: usize) -> Vec<u8> {
    let start = c.pins.iter().position(|p| line(*p) == b'K').expect("SYNC");
    (0..bits)
        .map(|i| line(c.pins[start + BIT * i + BIT / 2]))
        .collect()
}

fn token_machine() -> Machine {
    let mut m = load("usb_ls.hex");
    reflected_crc(&mut m, 5, 0x14, 0x1F, 0x06);
    m.start(3);
    m
}

fn data_machine() -> Machine {
    let mut m = load("usb_ls.hex");
    reflected_crc(&mut m, 16, 0xA001, 0xFFFF, 0xB001);
    m.start(3);
    m
}

fn loopback(m: &mut Machine, tx: &[u8], clocks: usize) -> Capture {
    drive(m, [tx, &[]], clocks, |_, out| (out & 3) << 4)
}

fn header(payload_bits: u8, crc_bits: u8) -> [u8; 2] {
    [16 + payload_bits, 4 * crc_bits + 2]
}

#[test]
fn tokens_match_published_packets() {
    // Address 0 endpoint 0 is `00 10`; it opens every enumeration.
    for (pid, field, packet) in [
        (SETUP, [0x00, 0x00], [SETUP, 0x00, 0x10]),
        (IN, [0x00, 0x00], [IN, 0x00, 0x10]),
        (OUT, [0x01, 0x00], [OUT, 0x01, 0xE8]),
    ] {
        let mut tx = header(11, 5).to_vec();
        tx.push(pid);
        tx.extend(field);
        let c = loopback(&mut token_machine(), &tx, 3000);
        let want = encode(&packet);
        assert_eq!(sampled(&c, want.len()), want, "PID {pid:#x}");
        assert_eq!(c.rx[1], [packet.as_slice(), &[0]].concat());
    }
}

#[test]
fn data_packets_are_stuffed_and_checked() {
    for payload in [
        &[0x80u8, 0x06, 0x00, 0x01, 0x00, 0x00, 0x40, 0x00][..],
        &[0xFF; 8],
        &[0x00],
        &[0x7E, 0xFC, 0x3F],
        &[],
    ] {
        for pid in [DATA0, DATA1] {
            let mut tx = header(8 * payload.len() as u8, 16).to_vec();
            tx.push(pid);
            tx.extend(payload);
            let packet = [&[pid], payload, &crc16(payload)].concat();
            let want = encode(&packet);
            let c = loopback(&mut data_machine(), &tx, 6000);
            assert_eq!(sampled(&c, want.len()), want, "{payload:x?}");
            assert_eq!(c.rx[1], [packet.as_slice(), &[0]].concat());
        }
    }
}

#[test]
fn setup_payload_crc_matches_the_get_descriptor_packet() {
    // GET_DESCRIPTOR(device), 64 bytes: the CRC-16 seen in any bus capture is DD 94.
    assert_eq!(crc16(&[0x80, 6, 0, 1, 0, 0, 0x40, 0]), [0xDD, 0x94]);
}

#[test]
fn handshakes_and_keep_alive() {
    let mut tx = Vec::new();
    for pid in [ACK, NAK] {
        tx.extend(header(0, 0));
        tx.push(pid);
        tx.extend([0, 2]); // keep-alive: SE0 and nothing else
    }
    let c = loopback(&mut data_machine(), &tx, 5000);
    assert_eq!(c.rx[1], [ACK, 0, NAK, 0]);
    let mut widths = Vec::new();
    let mut run = 0usize;
    // Skip the clock before the first drive, when no pin has been set yet.
    for p in &c.pins[4..] {
        if line(*p) == b'0' {
            run += 1;
        } else {
            if run > 1 {
                widths.push(run);
            }
            run = 0;
        }
    }
    // Two bits, less one clock when D- was the high line: D- moves a clock later.
    assert_eq!(widths.len(), 4);
    assert!(widths.iter().all(|w| (79..=80).contains(w)), "{widths:?}");
}

#[test]
fn output_enable_covers_every_packet_and_nothing_else() {
    let tx = [&header(0, 0)[..], &[ACK, 0, 2]].concat();
    let c = loopback(&mut data_machine(), &tx, 3000);
    let on: Vec<bool> = c.pins[8..].iter().map(|p| p & 4 == 0).collect();
    let starts = on.windows(2).filter(|w| w[1] && !w[0]).count();
    assert_eq!(starts, 2, "one packet and one keep-alive");
    for (i, p) in c.pins[8..].iter().enumerate() {
        assert!(
            on[i] || line(*p) == b'J',
            "clock {i}: bus state sent while off"
        );
    }
    // Released a full bit after SE0, so the bus is driven back to idle first.
    let end = on.windows(2).position(|w| w[0] && !w[1]).expect("end");
    assert!(c.pins[8..][end - 38..=end].iter().all(|p| line(*p) == b'J'));
}

#[test]
fn edges_stay_on_the_bit_grid() {
    let mut tx = header(64, 16).to_vec();
    tx.push(DATA0);
    tx.extend([0xFF, 0xFF, 0x00, 0x55, 0xFF, 0xFF, 0xFF, 0x01]);
    let c = loopback(&mut data_machine(), &tx, 6000);
    let start = c.pins.iter().position(|p| p & 1 != 0).expect("K");
    let edges: Vec<usize> = (start..c.pins.len())
        .filter(|i| (c.pins[*i] ^ c.pins[i - 1]) & 1 != 0)
        .collect();
    assert!(edges.len() > 40);
    assert!(edges.iter().all(|i| (i - start) % BIT == 0));
}

/// Play a line-state sequence at `period` hundredths of a clock per bit.
fn play(m: &mut Machine, line: &[u8], period: usize) -> Capture {
    let clocks = 200 + line.len() * period / 100 + 400;
    drive(m, [&[], &[]], clocks, |now, _| {
        let bit = (now >= 200).then(|| (now - 200) * 100 / period);
        let state = bit.and_then(|b| line.get(b)).unwrap_or(&b'J');
        match state {
            b'K' => 0x10,
            b'0' => 0x00,
            _ => 0x20,
        }
    })
}

#[test]
fn receiver_tracks_a_clock_that_is_off_by_the_usb_limit() {
    let payload = [0xFFu8, 0xFF, 0x00, 0x12, 0xFF, 0x34, 0x56, 0xFF];
    let packet = [&[DATA1], payload.as_slice(), &crc16(&payload)].concat();
    // Low speed allows 1.5 percent. Lock holds for 2 percent both ways.
    let mut period = 3920usize;
    while period <= 4080 {
        let c = play(&mut data_machine(), &encode(&packet), period);
        assert_eq!(c.rx[1], [packet.as_slice(), &[0]].concat(), "{period}");
        period += 10;
    }
}

#[test]
fn damaged_packets_are_flagged() {
    let payload = [0x10u8, 0x32, 0x54];
    let packet = [&[DATA0], payload.as_slice(), &crc16(&payload)].concat();
    let mut bad = packet.clone();
    let mut bit = 8usize;
    while bit < 8 * packet.len() {
        bad[bit / 8] ^= 1 << (bit % 8);
        let c = play(&mut data_machine(), &encode(&bad), 4000);
        assert_eq!(c.rx[1], [bad.as_slice(), &[1]].concat(), "flip {bit}");
        bad[bit / 8] ^= 1 << (bit % 8);
        bit += 1;
    }
}

#[test]
fn a_seventh_one_is_a_stuff_error_and_the_next_packet_survives() {
    let mut wire = encode(&[DATA0, 0xFF]);
    // Break the first stuffed zero by holding the level for a seventh one.
    let hold = wire.windows(7).position(|w| w.iter().all(|s| *s == w[0]));
    let first = hold.expect("six ones follow a transition");
    let from = first + 7;
    let last = wire.len() - 3;
    for s in &mut wire[from..last] {
        *s = if *s == b'J' { b'K' } else { b'J' };
    }
    wire.extend([b'J'; 4]);
    wire.extend(encode(&[ACK]));
    let c = play(&mut data_machine(), &wire, 4000);
    assert_eq!(c.rx[1], [DATA0, 2, ACK, 0]);
}
