//! Can one lane send 10BASE-T at 10 Mbps, 6 clocks per bit, if its FIFO never runs dry?

mod common;

use common::{drive, reflected_crc, Capture};
use pe_toolchain::asm::assemble;
use pe_toolchain::sim::Machine;
use std::collections::VecDeque;

const BIT: usize = 6;
/// Clocks from a pin output to the lane reading it back: pad, then two synchronizer stages.
/// The model has one of the three, so the wire adds the rest.
const NOMINAL: usize = 2;

fn crc32(data: &[u8]) -> [u8; 4] {
    let mut crc = u32::MAX;
    for byte in data {
        crc ^= *byte as u32;
        for _ in 0..8 {
            crc = (crc >> 1) ^ (0xEDB8_8320 * (crc & 1));
        }
    }
    (!crc).to_le_bytes()
}

/// Line levels per half bit, from the first preamble bit to the end of the FCS.
fn manchester(data: &[u8]) -> Vec<bool> {
    let preamble = [0x55, 0x55, 0x55, 0x55, 0x55, 0x55, 0x55, 0xD5];
    preamble
        .iter()
        .chain(data)
        .chain(&crc32(data))
        .flat_map(|byte| (0..8).map(move |i| (byte >> i) & 1 != 0))
        .flat_map(|bit| [!bit, bit])
        .collect()
}

fn request(data: &[u8]) -> Vec<u8> {
    let head = [data.len() as u8, data.len().div_ceil(256) as u8];
    [&head, data].concat()
}

/// Send `tx` with P2 read back `delay` clocks late.
fn send(tx: &[u8], clocks: usize, delay: usize) -> Capture {
    let image = assemble(include_str!("../../programs/eth_tx_10m.s")).expect("assembles");
    let mut m = Machine::new(image.words);
    reflected_crc(&mut m, 32, 0xEDB8_8320, u32::MAX, 0xDEBB_20E3);
    m.start(1);
    let mut late = [0u8; 8];
    drive(&mut m, [tx, &[]], clocks, move |now, out| {
        late[now % 8] = out;
        late[(now + 8 - delay) % 8]
    })
}

/// Every clock of the frame must be right, so a late or early edge fails too.
fn check(data: &[u8], delay: usize) {
    let want = manchester(data);
    let c = send(&request(data), want.len() * BIT / 2 + 400, delay);
    let start = c.pins.iter().position(|p| p & 2 != 0).expect("enable");
    let level = |clock: usize| c.pins[start + clock] & 1 != 0;
    let wrong = (0..want.len() * BIT / 2).find(|t| level(*t) != want[t / (BIT / 2)]);
    assert_eq!(wrong, None, "{} bytes, delay {delay}", data.len());
    let end = start + want.len() * BIT / 2;
    assert!(c.pins[end..end + 3 * BIT].iter().all(|p| p & 3 == 3));
    assert_eq!(
        c.pins.last().expect("pins") & 0xB,
        0,
        "line released, no underrun"
    );
}

fn pattern(len: usize) -> Vec<u8> {
    (0..len).map(|i| (i * 167 + (i >> 8)) as u8).collect()
}

#[test]
fn frames_of_every_page_boundary_are_exact_to_the_clock() {
    check(b"123456789", NOMINAL);
    for len in [1usize, 2, 60, 255, 256, 257, 512, 513, 1514] {
        check(&pattern(len), NOMINAL);
    }
}

#[test]
fn every_byte_value_is_sent_in_every_bit_state() {
    for last in 0..=255u8 {
        check(&[0x00, last, !last, last], NOMINAL);
    }
}

#[test]
fn one_clock_of_extra_pad_delay_is_tolerated() {
    check(&pattern(300), NOMINAL + 1);
}

#[test]
fn back_to_back_frames_keep_the_gap() {
    let data = pattern(60);
    let c = send(&[request(&data), request(&data)].concat(), 9_000, NOMINAL);
    let enable: Vec<usize> = (1..c.pins.len())
        .filter(|i| (c.pins[*i] ^ c.pins[i - 1]) & 2 != 0)
        .collect();
    assert_eq!(enable.len(), 4);
    assert!(enable[2] - enable[1] >= 96 * BIT, "interframe gap");
}

#[test]
fn an_empty_fifo_drops_the_line_and_raises_the_flag() {
    let want = manchester(&pattern(60)).len() * BIT / 2;
    for given in 1..60 {
        let mut tx = request(&pattern(60));
        tx.truncate(2 + given);
        let c = send(&tx, want + 400, NOMINAL);
        assert_eq!(c.pins.last().expect("pins") & 0xB, 8, "{given}");
        let on = c.pins.iter().filter(|p| *p & 2 != 0).count();
        assert!(on < want, "{given}: a short frame must not look whole");
    }
}

/// Clocks per byte of a burst write at the SPI limit: 8 SCK periods of 8 clocks.
const BURST_BYTE: usize = 64;
/// Bytes loaded before a long frame may start. The rest arrive while it is sent.
const HEAD_START: usize = 384;

/// Send one frame through a deep byte queue that opens once `head_start` bytes wait in it.
/// Returns the pins and the fullest the queue got.
fn send_from_queue(tx: &[u8], head_start: usize) -> (Vec<u8>, usize) {
    let image = assemble(include_str!("../../programs/eth_tx_10m.s")).expect("assembles");
    let mut m = Machine::new(image.words);
    reflected_crc(&mut m, 32, 0xEDB8_8320, u32::MAX, 0xDEBB_20E3);
    m.start(1);
    let mut queue: VecDeque<u8> = VecDeque::new();
    let (mut open, mut peak) = (false, 0usize);
    let mut pins = Vec::new();
    for now in 0..tx.len() * (BURST_BYTE + 8 * BIT) + 2_000 {
        if now % BURST_BYTE == 0 {
            queue.extend(tx.get(now / BURST_BYTE));
        }
        open |= queue.len() >= head_start.min(tx.len());
        peak = peak.max(queue.len());
        let next = queue.front().copied().filter(|_| open);
        if next.is_some_and(|byte| m.push_tx(0, byte).is_ok()) {
            queue.pop_front();
        }
        let late = pins.len().checked_sub(NOMINAL).map_or(0, |i| pins[i]);
        pins.push(m.lane[0].pin_out);
        m.set_uio(late);
        m.step();
    }
    (pins, peak)
}

#[test]
fn a_burst_host_feeds_the_longest_frame_from_a_queue() {
    for len in [60usize, 383, 384, 1514] {
        let data = pattern(len);
        let want = manchester(&data);
        let (pins, peak) = send_from_queue(&request(&data), HEAD_START);
        let start = pins.iter().position(|p| p & 2 != 0).expect("enable");
        let level = |clock: usize| pins[start + clock] & 1 != 0;
        let wrong = (0..want.len() * BIT / 2).find(|t| level(*t) != want[t / (BIT / 2)]);
        assert_eq!(wrong, None, "{len}");
        assert!(peak <= HEAD_START, "{len}: {peak}");
    }
}

#[test]
fn a_shorter_head_start_runs_dry() {
    // Shows that the test above depends on the head start.
    let (pins, _) = send_from_queue(&request(&pattern(1514)), HEAD_START - 32);
    assert_eq!(pins.last().expect("pins") & 0xB, 8);
}
