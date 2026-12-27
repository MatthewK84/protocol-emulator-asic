//! `programs/eth_10baset*.s` against an independent model of 802.3 framing.

mod common;

use common::{drive, load, reflected_crc, Capture};
use pe_toolchain::sim::Machine;

const BIT: usize = 40;
const GOOD: u8 = 0;
const BAD_FCS: u8 = 1;
const BAD_CODE: u8 = 2;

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

/// An ARP request padded to the 60-byte minimum, without its FCS.
fn arp_request() -> Vec<u8> {
    let mut f = vec![0xFF; 6];
    f.extend([0x02, 0, 0, 0, 0, 1]); // locally administered source
    f.extend([0x08, 0x06, 0, 1, 8, 0, 6, 4, 0, 1]);
    f.extend([0x02, 0, 0, 0, 0, 1, 192, 0, 2, 1]); // documentation addresses
    f.extend([0, 0, 0, 0, 0, 0, 192, 0, 2, 2]);
    f.resize(60, 0);
    f
}

fn with_fcs(data: &[u8]) -> Vec<u8> {
    [data, &crc32(data)].concat()
}

/// Half-bit levels from the first preamble bit to the end of the FCS.
fn manchester(frame: &[u8]) -> Vec<bool> {
    let preamble = [0x55, 0x55, 0x55, 0x55, 0x55, 0x55, 0x55, 0xD5];
    preamble
        .iter()
        .chain(frame)
        .flat_map(|byte| (0..8).map(move |i| (byte >> i) & 1 != 0))
        .flat_map(|bit| [!bit, bit])
        .collect()
}

fn machine(program: &str, lanes: u8) -> Machine {
    let mut m = load(program);
    reflected_crc(&mut m, 32, 0xEDB8_8320, u32::MAX, 0xDEBB_20E3);
    m.start(lanes);
    m
}

fn request(data: &[u8]) -> Vec<u8> {
    let head = [data.len() as u8, data.len().div_ceil(256) as u8];
    [&head, data].concat()
}

fn loopback(tx: &[u8], clocks: usize) -> Capture {
    let mut m = machine("eth_10baset.hex", 3);
    drive(&mut m, [tx, &[]], clocks, |_, out| (out & 1) << 4)
}

/// Levels in the middle of every half bit, from the driver enable on.
fn sampled(c: &Capture, halves: usize) -> Vec<bool> {
    let start = c.pins.iter().position(|p| p & 2 != 0).expect("enable");
    let half = BIT / 2;
    (0..halves)
        .map(|i| c.pins[start + half * i + half / 2] & 1 != 0)
        .collect()
}

#[test]
fn published_check_value_goes_out_as_the_fcs() {
    // CRC-32 of "123456789" is CBF43926 in every catalogue. Low byte goes first.
    let frame = [b"123456789".as_slice(), &[0x26, 0x39, 0xF4, 0xCB]].concat();
    let c = loopback(&request(b"123456789"), 12_000);
    let want = manchester(&frame);
    assert_eq!(sampled(&c, want.len()), want);
    assert_eq!(c.rx[1], [frame.as_slice(), &[GOOD]].concat());
}

#[test]
fn frames_of_every_page_boundary_loop_back() {
    for len in [60usize, 255, 256, 257, 512, 1514] {
        let data: Vec<u8> = (0..len).map(|i| (i * 167 + (i >> 8)) as u8).collect();
        let frame = with_fcs(&data);
        let c = loopback(&request(&data), (len + 20) * 8 * BIT);
        let want = manchester(&frame);
        assert_eq!(sampled(&c, want.len()), want, "{len}");
        assert_eq!(c.rx[1], [frame.as_slice(), &[GOOD]].concat(), "{len}");
    }
}

#[test]
fn frame_end_and_gap_follow_the_standard() {
    let data = arp_request();
    let two = [request(&data), request(&data)].concat();
    let c = loopback(&two, 60_000);
    let enable: Vec<usize> = (1..c.pins.len())
        .filter(|i| (c.pins[*i] ^ c.pins[i - 1]) & 2 != 0)
        .collect();
    assert_eq!(enable.len(), 4);
    let bits = (8 + 64) * 8 * BIT;
    assert_eq!(enable[1] - enable[0], bits + 3 * BIT);
    assert!(c.pins[enable[0] + bits..enable[1]]
        .iter()
        .all(|p| p & 1 != 0));
    assert!(enable[2] - enable[1] >= 96 * BIT, "interframe gap");
    let edges = (enable[0] + 1..enable[0] + bits)
        .filter(|i| (c.pins[*i] ^ c.pins[i - 1]) & 1 != 0)
        .all(|i| (i - enable[0]).is_multiple_of(BIT / 2));
    assert!(edges, "every edge is on the half-bit grid");
}

#[test]
fn idle_line_carries_link_pulses() {
    let c = loopback(&[], 2_100_000);
    let rises: Vec<usize> = (1..c.pins.len())
        .filter(|i| c.pins[*i] & !c.pins[i - 1] & 1 != 0)
        .collect();
    assert_eq!(rises.len(), 2);
    // 16 ms +/- 8 ms at 60 MHz, and 100 ns wide.
    assert!((480_000..1_440_000).contains(&(rises[1] - rises[0])));
    assert!(c.pins[rises[0]..rises[0] + 6].iter().all(|p| p & 1 != 0));
    assert_eq!(c.pins[rises[0] + 6] & 1, 0);
    assert!(c.rx[1].is_empty(), "a link pulse is not a frame");
}

#[test]
fn underrun_stops_the_frame_without_an_fcs() {
    let mut tx = request(&arp_request());
    tx.truncate(20);
    let c = loopback(&tx, 30_000);
    assert_eq!(c.pins.last().expect("pins") & 7, 4, "P2 flags the underrun");
    assert_eq!(c.rx[1].last(), Some(&BAD_FCS));
}

/// Half-bit levels on a receiver pin. Times are in thousandths of a clock.
fn play(m: &mut Machine, halves: &[bool], half: usize, start: usize, lane: u32) -> Capture {
    let clocks = start / 1000 + halves.len() * half / 1000 + 6000;
    drive(m, [&[], &[]], clocks, |now, _| {
        let at = (now * 1000).checked_sub(start).map(|t| t / half);
        // 250 ns high end the frame, the shortest allowed, then the line idles low.
        let level = match at {
            Some(i) if i < halves.len() => halves[i],
            Some(i) => i < halves.len() + 5,
            None => false,
        };
        (level as u8) << lane
    })
}

#[test]
fn receiver_flags_flips_and_code_violations() {
    let data = b"\x02\x00\x00\x00\x00\x01Z7".to_vec();
    let frame = with_fcs(&data);
    let good = manchester(&frame);
    let mut bit = 64usize;
    while bit < good.len() / 2 {
        let mut bad = good.clone();
        bad.swap(2 * bit, 2 * bit + 1); // valid code, wrong value
        let mut m = machine("eth_10baset.hex", 2);
        let c = play(&mut m, &bad, 20_000, 100_000, 4);
        assert_eq!(c.rx[1].last(), Some(&BAD_FCS), "flip {bit}");
        assert_eq!(c.rx[1].len(), frame.len() + 1);
        bad = good.clone();
        bad[2 * bit] = bad[2 * bit + 1]; // no edge in the middle of the bit
        let mut m = machine("eth_10baset.hex", 2);
        let c = play(&mut m, &bad, 20_000, 100_000, 4);
        let last = *c.rx[1].last().expect("status");
        assert!(
            last == BAD_CODE || last == BAD_FCS,
            "violation {bit}: {last}"
        );
        bit += 1;
    }
}

/// Status and length of one frame seen by the 10 Mbps monitor.
fn monitor(halves: &[bool], half: usize, start: usize) -> Vec<u8> {
    let mut m = machine("eth_10baset_rx.hex", 1);
    m.crc_cfg[0] = m.crc_cfg[1]; // lane 0 receives here
    let c = play(&mut m, halves, half, start, 0);
    c.rx[0].clone()
}

#[test]
fn monitor_checks_frames_at_ten_megabits() {
    for len in [60usize, 251, 252, 253, 508, 1514] {
        let data: Vec<u8> = (0..len).map(|i| (i * 89 + (i >> 8)) as u8).collect();
        let total = (len + 4) as u16;
        let got = monitor(&manchester(&with_fcs(&data)), 3000, 100_000);
        assert_eq!(got, [&[GOOD], total.to_le_bytes().as_slice()].concat());
    }
}

#[test]
fn monitor_works_when_the_receiver_idles_high() {
    // RS-485 style receivers output a one on a quiet line.
    let mut line = vec![true; 40];
    for _ in 0..3 {
        line.extend(manchester(&with_fcs(&arp_request())));
        line.extend([true; 192]);
    }
    assert_eq!(monitor(&line, 3000, 0), [GOOD, 64, 0].repeat(3));
}

#[test]
fn monitor_accepts_any_phase_and_twice_the_clock_tolerance() {
    let data: Vec<u8> = (0..1514).map(|i| (i * 89) as u8).collect();
    let halves = manchester(&with_fcs(&data));
    // 802.3 allows 100 ppm at each end. 3000 +/- 1 is 333 ppm.
    for half in [2999, 3000, 3001] {
        let mut phase = 0usize;
        while phase < 1000 {
            let got = monitor(&halves, half, 100_000 + phase);
            assert_eq!(got, [GOOD, 0xEE, 0x05], "half {half} phase {phase}");
            phase += 125;
        }
    }
}

#[test]
fn monitor_rejects_every_single_bit_flip() {
    let good = manchester(&with_fcs(&arp_request()));
    let mut bit = 64usize;
    while bit < good.len() / 2 {
        let mut bad = good.clone();
        bad.swap(2 * bit, 2 * bit + 1);
        assert_eq!(monitor(&bad, 3000, 100_000), [BAD_FCS, 64, 0], "{bit}");
        bit += 1;
    }
}

#[test]
fn monitor_keeps_up_with_back_to_back_minimum_frames() {
    let frame = manchester(&with_fcs(&arp_request()));
    let mut line = Vec::new();
    for _ in 0..5 {
        line.extend(&frame);
        line.extend([true; 5]);
        line.extend([false; 187]); // the rest of the 96-bit gap
    }
    assert_eq!(monitor(&line, 3000, 100_000), [GOOD, 64, 0].repeat(5));
}
