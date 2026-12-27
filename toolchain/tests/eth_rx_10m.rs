//! Can one lane receive 10BASE-T at 10 Mbps and keep every byte, if its FIFO never fills?

mod common;

use common::{drive, reflected_crc};
use pe_toolchain::asm::assemble;
use pe_toolchain::sim::Machine;

const GOOD: u8 = 0;
const BAD: u8 = 1;
/// Half a bit in thousandths of a clock.
const HALF: usize = 3000;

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

fn with_fcs(data: &[u8]) -> Vec<u8> {
    [data, &crc32(data)].concat()
}

/// Line levels per half bit, from the first preamble bit to the end of the FCS.
fn manchester(frame: &[u8]) -> Vec<bool> {
    let preamble = [0x55, 0x55, 0x55, 0x55, 0x55, 0x55, 0x55, 0xD5];
    preamble
        .iter()
        .chain(frame)
        .flat_map(|byte| (0..8).map(move |i| (byte >> i) & 1 != 0))
        .flat_map(|bit| [!bit, bit])
        .collect()
}

/// What the lane pushes while `halves` plays on P0.
fn receive(halves: &[bool], half: usize, start: usize) -> Vec<u8> {
    let image = assemble(include_str!("../../programs/eth_rx_10m.s")).expect("assembles");
    let mut m = Machine::new(image.words);
    reflected_crc(&mut m, 32, 0xEDB8_8320, u32::MAX, 0xDEBB_20E3);
    m.crc_cfg[0] = m.crc_cfg[1];
    m.start(1);
    let clocks = start / 1000 + halves.len() * half / 1000 + 6000;
    let capture = drive(&mut m, [&[], &[]], clocks, |now, _| {
        let at = (now * 1000).checked_sub(start).map(|t| t / half);
        // 250 ns high end the frame, the shortest allowed, then the line idles low.
        let level = match at {
            Some(i) if i < halves.len() => halves[i],
            Some(i) => i < halves.len() + 5,
            None => false,
        };
        level as u8
    });
    capture.rx[0].clone()
}

/// The bytes and trailer a host should read for one frame.
fn expected(frame: &[u8], verdict: u8) -> Vec<u8> {
    let mut want: Vec<u8> = frame.iter().map(|b| b.reverse_bits()).collect();
    want.push(verdict);
    want.extend((frame.len() as u16).to_le_bytes());
    want
}

fn pattern(len: usize) -> Vec<u8> {
    (0..len).map(|i| (i * 167 + (i >> 8)) as u8).collect()
}

#[test]
fn every_byte_is_kept_across_length_pages() {
    for len in [1usize, 60, 250, 251, 252, 253, 508, 764, 1514] {
        let frame = with_fcs(&pattern(len));
        let got = receive(&manchester(&frame), HALF, 100_000);
        assert_eq!(got, expected(&frame, GOOD), "{len}");
    }
}

#[test]
fn every_byte_value_is_kept_where_the_length_carries() {
    // Byte 255 makes the count carry. Its later bits run through the page branch.
    for value in 0..=255u8 {
        let mut data = pattern(260);
        data[254..258].copy_from_slice(&[value, !value, value, value]);
        let frame = with_fcs(&data);
        let got = receive(&manchester(&frame), HALF, 100_000);
        assert_eq!(got, expected(&frame, GOOD), "{value}");
    }
}

#[test]
fn any_phase_and_twice_the_clock_tolerance_work() {
    let frame = with_fcs(&pattern(1514));
    let halves = manchester(&frame);
    // 802.3 allows 100 ppm at each end. 3000 +/- 1 is 333 ppm.
    for half in [HALF - 1, HALF, HALF + 1] {
        for phase in (0..1000).step_by(125) {
            let got = receive(&halves, half, 100_000 + phase);
            let same = got == expected(&frame, GOOD);
            assert!(same, "half {half} phase {phase}");
        }
    }
}

#[test]
fn every_single_bit_flip_is_rejected_and_kept() {
    let frame = with_fcs(&pattern(60));
    let good = manchester(&frame);
    for bit in 0..frame.len() * 8 {
        let mut line = good.clone();
        line.swap(2 * (bit + 64), 2 * (bit + 64) + 1);
        let mut flipped = frame.clone();
        flipped[bit / 8] ^= 1 << (bit % 8);
        let got = receive(&line, HALF, 100_000);
        assert_eq!(got, expected(&flipped, BAD), "{bit}");
    }
}

#[test]
fn back_to_back_frames_are_all_kept() {
    let frame = with_fcs(&pattern(60));
    let mut line = Vec::new();
    for _ in 0..5 {
        line.extend(manchester(&frame));
        line.extend([true; 5]);
        line.extend([false; 187]); // the rest of the 96-bit gap
    }
    let got = receive(&line, HALF, 100_000);
    assert_eq!(got, expected(&frame, GOOD).repeat(5));
}
