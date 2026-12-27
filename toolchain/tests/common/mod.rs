//! Runs one program on the cycle-exact model with an external wire between lanes.

use pe_toolchain::hex::read_hex;
use pe_toolchain::sim::{CrcCfg, Machine};
use std::path::Path;

pub struct Capture {
    /// Lane outputs per clock, as {lane 1 pins, lane 0 pins}.
    pub pins: Vec<u8>,
    /// Lane output enables per clock, packed the same way.
    pub oe: Vec<u8>,
    pub rx: [Vec<u8>; 2],
    pub halted: bool,
}

#[allow(dead_code)] // not every test file loads a published program
pub fn load(program: &str) -> Machine {
    let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("../programs");
    Machine::new(read_hex(&dir.join(program)).expect("image"))
}

/// CRC settings for a reflected code. The receiver's XOR is the good-frame residue.
#[allow(dead_code)] // not every test file that includes this module needs a CRC
pub fn reflected_crc(m: &mut Machine, width: u8, poly: u32, ones: u32, residue: u32) {
    let xors = [ones, residue];
    let mut lane = 0usize;
    while lane < 2 {
        m.crc_cfg[lane] = CrcCfg {
            poly,
            init: ones,
            xor: xors[lane],
            width,
            refin: true,
            refout: false,
        };
        lane += 1;
    }
}

/// Feed the FIFOs like a fast host and drive `uio_in` from `wire(clock, outputs)`.
pub fn drive(
    m: &mut Machine,
    tx: [&[u8]; 2],
    clocks: usize,
    mut wire: impl FnMut(usize, u8) -> u8,
) -> Capture {
    let mut c = Capture {
        pins: Vec::new(),
        oe: Vec::new(),
        rx: [Vec::new(), Vec::new()],
        halted: false,
    };
    let mut sent = [0usize; 2];
    let mut now = 0usize;
    while now < clocks && !c.halted {
        let mut lane = 0usize;
        while lane < 2 {
            if sent[lane] < tx[lane].len() && m.push_tx(lane, tx[lane][sent[lane]]).is_ok() {
                sent[lane] += 1;
            }
            c.rx[lane].extend(m.pop_rx(lane));
            lane += 1;
        }
        let out = m.lane[0].pin_out | (m.lane[1].pin_out << 4);
        c.pins.push(out);
        c.oe.push(m.lane[0].pin_oe | (m.lane[1].pin_oe << 4));
        m.set_uio(wire(now, out));
        m.step();
        c.halted = m.lane[0].halted && m.lane[1].halted;
        now += 1;
    }
    let mut lane = 0usize;
    while lane < 2 {
        while let Some(b) = m.pop_rx(lane) {
            c.rx[lane].push(b);
        }
        lane += 1;
    }
    c
}
