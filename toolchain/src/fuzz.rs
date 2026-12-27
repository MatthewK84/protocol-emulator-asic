//! Constrained-random stimulus for the three-way co-simulation.
//!
//! Output is a set of program images and one pin-level word per clock. A case
//! depends only on the seed and its own index, so any case replays alone.

#![forbid(unsafe_code)]

use crate::isa::*;

pub const LOAD: u32 = 1 << 23;
pub const GLITCH: u32 = 1 << 22;
const ENA: u32 = 1 << 17;
const RST_N: u32 = 1 << 16;
const SCK: u8 = 1 << 0;
const CS_N: u8 = 1 << 1;
const MOSI: u8 = 1 << 2;
const RUN: u8 = 1 << 3;
const STEP: u8 = 1 << 4;
const EXT_TRIG: u8 = 1 << 5;
const CASE_CYCLES: usize = 1200;
/// Room for the last host command of a case, which may run past CASE_CYCLES.
const MAX_STIM: usize = 3 * CASE_CYCLES;
const MAX_FRAME: usize = 10;
/// Longest burst command: opcode, lane, and enough bytes to reach a start level of 1.
const MAX_BURST: usize = 16;

pub struct Case {
    pub image: [u16; IMEM_WORDS],
    pub stim: Stim,
}

/// SplitMix64: small, seedable, and identical on every host.
struct Rng(u64);

impl Rng {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    }

    fn below(&mut self, n: u32) -> u32 {
        assert!(n > 0);
        ((self.next() >> 32) % n as u64) as u32
    }

    fn percent(&mut self, p: u32) -> bool {
        self.below(100) < p
    }

    fn byte(&mut self) -> u8 {
        self.next() as u8
    }

    /// Index into a table of weights.
    fn pick(&mut self, weights: &[u32]) -> usize {
        let mut left = self.below(weights.iter().sum());
        let mut i = 0usize;
        while i < weights.len() {
            if left < weights[i] {
                return i;
            }
            left -= weights[i];
            i += 1;
        }
        weights.len() - 1
    }
}

/// One pin word per clock in a fixed buffer. A case that overran it would panic.
pub struct Stim {
    words: [u32; MAX_STIM],
    len: usize,
}

impl Stim {
    fn empty() -> Stim {
        Stim {
            words: [0; MAX_STIM],
            len: 0,
        }
    }

    fn push(&mut self, word: u32) {
        assert!(self.len < MAX_STIM, "stimulus buffer full");
        self.words[self.len] = word;
        self.len += 1;
    }

    pub fn as_slice(&self) -> &[u32] {
        &self.words[..self.len]
    }
}

pub fn generate(seed: u64, index: u64) -> Case {
    let mut rng = Rng(seed);
    let base = rng.next();
    let mut rng = Rng(base ^ index.wrapping_mul(0xD6E8_FEB8_6659_FD93));
    let image = program(&mut rng);
    let half = [2, 2, 3, 5][rng.below(4) as usize];
    let mut d = Driver {
        rng,
        stim: Stim::empty(),
        ui: CS_N,
        uio: 0,
        level: ENA | RST_N,
        half,
        buffered: index.is_multiple_of(3),
        buf_lane: [0; 2],
        pin_mode: 0,
        pin_left: 0,
        period: 8,
    };
    d.run_case();
    Case {
        image,
        stim: d.stim,
    }
}

// ---- programs ------------------------------------------------------------

/// Weight of each opcode, NOP..GET.
const OP_WEIGHT: [u32; 20] = [
    2, 8, 8, 5, 8, 7, 8, 9, 7, 10, 10, 6, 14, 10, 14, 3, 18, 0, 3, 9,
];
const REG_WEIGHT: [u32; 8] = [30, 14, 12, 14, 14, 12, 3, 1];

fn reg(rng: &mut Rng) -> u16 {
    rng.pick(&REG_WEIGHT) as u16
}

fn program(rng: &mut Rng) -> [u16; IMEM_WORDS] {
    let mut image = [0u16; IMEM_WORDS];
    let mut pc = 0usize;
    while pc < IMEM_WORDS {
        image[pc] = instruction(rng, pc);
        pc += 1;
    }
    // Both lanes usually start with a short watchdog so stalls resolve quickly.
    let mut lane = 0usize;
    while lane < 2 {
        if rng.percent(92) {
            let limit = 1 + rng.below(60) as u16;
            image[lane * 128] = word(OP_LDI, (REG_WDL as u16) << 8 | limit);
        }
        lane += 1;
    }
    image
}

fn word(op: u8, payload: u16) -> u16 {
    (op as u16) << 11 | (payload & 0x07FF)
}

fn instruction(rng: &mut Rng, pc: usize) -> u16 {
    let raw = rng.next() as u16;
    match rng.below(1000) {
        0..=2 => return raw | 0xA000, // illegal opcode
        3..=5 => return word(OP_HALT, 0),
        6..=20 => return raw,
        _ => {}
    }
    let op = rng.pick(&OP_WEIGHT) as u8;
    let payload = match op {
        OP_DELAY => delay(rng, raw),
        OP_LDI => reg(rng) << 8 | (raw & 0xFF),
        OP_MOV => reg(rng) << 8 | reg(rng) << 5,
        OP_ALU => (raw & 0x700) | reg(rng) << 5 | (raw & 0x1F),
        OP_JMP => (raw & 0x700) | target(rng, pc),
        OP_DJNZ => reg(rng) << 8 | target(rng, pc),
        OP_SYNC => (rng.below(6) as u16) << 8 | (raw & 3),
        OP_CFG => (rng.below(3) as u16) << 8 | (raw & 0xFF),
        OP_GET => reg(rng) << 8 | (raw & 0xE0),
        _ => raw & 0x07FF,
    };
    word(op, payload)
}

fn delay(rng: &mut Rng, raw: u16) -> u16 {
    let short = 1 + rng.below(12) as u16;
    match rng.below(100) {
        0 => raw & 0x07FF,
        1..=5 => 0x100,
        6..=40 => 0x400 | (raw & 0x380) | short,
        _ => short,
    }
}

/// Mostly nearby branches, which build loops instead of random walks.
fn target(rng: &mut Rng, pc: usize) -> u16 {
    if rng.percent(10) {
        return rng.byte() as u16;
    }
    (pc as u16)
        .wrapping_add(rng.below(24) as u16)
        .wrapping_sub(10)
        & 0xFF
}

// ---- pins and host -------------------------------------------------------

struct Driver {
    rng: Rng,
    stim: Stim,
    ui: u8,
    uio: u8,
    level: u32,
    half: u32,
    /// Every third case works the packet buffers hard.
    buffered: bool,
    /// Lanes the buffers were last pointed at: transmit, receive.
    buf_lane: [u8; 2],
    pin_mode: u32,
    pin_left: u32,
    period: u32,
}

impl Driver {
    fn run_case(&mut self) {
        self.reset(true);
        self.idle(4);
        self.configure();
        self.restart();
        self.ui |= RUN;
        while self.stim.len < CASE_CYCLES {
            match self.rng.below(100) {
                0..=49 => {
                    let n = 5 + self.rng.below(60);
                    self.idle(n);
                }
                50..=79 if self.buffered && self.rng.percent(70) => self.buffer_command(),
                50..=79 => self.command(),
                80..=87 => self.restart(),
                88..=95 => self.pause(),
                _ => {
                    self.reset(false);
                    self.idle(3);
                    self.restart();
                }
            }
        }
    }

    /// Emit one clock with the current pins.
    fn clock(&mut self) {
        self.move_pins();
        let mut w = self.level | (self.uio as u32) << 8 | self.ui as u32;
        if self.rng.percent(5) {
            w |= GLITCH;
        }
        self.stim.push(w);
    }

    fn idle(&mut self, n: u32) {
        let mut i = 0u32;
        while i < n {
            self.clock();
            i += 1;
        }
    }

    fn move_pins(&mut self) {
        if self.pin_left == 0 {
            self.pin_mode = self.rng.below(4);
            self.pin_left = 20 + self.rng.below(200);
            self.period = 1 + self.rng.below(16);
        }
        self.pin_left -= 1;
        match self.pin_mode {
            1 => self.uio ^= self.rng.byte() & self.rng.byte() & self.rng.byte(),
            2 => self.uio = self.rng.byte(),
            3 if self.pin_left.is_multiple_of(self.period) => self.uio ^= self.rng.byte(),
            _ => {}
        }
        if self.rng.percent(1) {
            self.ui ^= EXT_TRIG;
        }
    }

    /// Reset through `rst_n`, deselect through `ena`, or both.
    fn reset(&mut self, first: bool) {
        self.level = [ENA, RST_N, 0][self.rng.below(3) as usize];
        self.ui = CS_N | (self.ui & RUN);
        if first {
            self.ui = CS_N;
        }
        let start = self.stim.len;
        let n = if first { 4 } else { 1 } + self.rng.below(4);
        self.idle(n);
        if first {
            self.stim.words[start] |= LOAD;
        }
        self.level = ENA | RST_N;
    }

    fn pause(&mut self) {
        self.ui &= !RUN;
        let n = 1 + self.rng.below(12);
        self.idle(n);
        let steps = self.rng.below(5);
        let mut i = 0u32;
        while i < steps {
            self.ui |= STEP;
            let hold = 1 + self.rng.below(4);
            self.idle(hold);
            self.ui &= !STEP;
            let gap = 1 + self.rng.below(4);
            self.idle(gap);
            i += 1;
        }
        if self.rng.percent(30) {
            self.command();
        }
        self.ui |= RUN;
    }

    /// CRC and edge settings, usually a narrow CRC so zero residues occur.
    fn configure(&mut self) {
        let mut lane = 0u8;
        while lane < 2 {
            if self.rng.percent(40) {
                let width = 1 + self.rng.below(if self.rng.0 & 1 == 0 { 5 } else { 32 }) as u8;
                let flags = self.rng.byte() & 0xC0;
                self.frame(&[0x0C, lane, 3, 0, 0, 0, flags | width]);
            }
            lane += 1;
        }
        if self.buffered || self.rng.percent(30) {
            let (ctrl, start) = self.buffer_setup();
            self.frame(&[0x11, ctrl, start]);
        }
        let pushes = self.rng.below(4);
        let mut i = 0u32;
        while i < pushes {
            let (lane, data) = (self.rng.byte() & 1, self.rng.byte());
            self.frame(&[0x06, lane, data]);
            i += 1;
        }
    }

    /// Bursts, buffer setup and levels, mostly well formed.
    fn buffer_command(&mut self) {
        let mut buf = [0u8; MAX_BURST];
        for byte in &mut buf {
            *byte = self.rng.byte();
        }
        buf[0] = [0x0F, 0x10, 0x11, 0x12][self.rng.pick(&[10, 9, 2, 2])];
        buf[1] &= 1;
        if buf[0] <= 0x10 && self.rng.percent(85) {
            buf[1] = self.buf_lane[(buf[0] == 0x10) as usize];
        }
        let len = match buf[0] {
            0x11 => {
                (buf[1], buf[2]) = self.buffer_setup();
                3
            }
            0x12 => 4,
            0x0F if self.rng.percent(60) => MAX_BURST - self.rng.below(5) as usize,
            _ => 3 + self.rng.below(MAX_BURST as u32 - 2) as usize,
        };
        self.frame(&buf[..len]);
    }

    /// Packet buffer control byte and a start level a short burst can reach.
    fn buffer_setup(&mut self) -> (u8, u8) {
        let raw = self.rng.byte();
        let ctrl = match self.rng.below(100) {
            0..=3 => raw,
            4..=24 => raw & 0x0F,
            _ => (raw & 0x0F) | 0x05, // both buffers on
        };
        self.buf_lane = [(ctrl >> 1) & 1, (ctrl >> 3) & 1];
        let start = [0, 1, 1, 1, 2, raw][self.rng.below(6) as usize];
        (ctrl, start)
    }

    fn restart(&mut self) {
        if self.rng.percent(75) {
            self.frame(&[0x0A]);
        }
        let mask = [3, 3, 3, 1, 2][self.rng.below(5) as usize];
        self.frame(&[0x08, mask]);
    }

    fn command(&mut self) {
        let r = self.rng.byte();
        let lane = if self.rng.percent(4) { r } else { r & 1 };
        let mut buf = [0u8; MAX_FRAME];
        let mut i = 1usize;
        while i < MAX_FRAME {
            buf[i] = self.rng.byte();
            i += 1;
        }
        buf[0] = self.rng.pick(&[
            2, 2, 5, 3, 7, 3, 14, 14, 3, 4, 2, 4, 5, 4, 3, 14, 14, 4, 4, 5, 3, 3,
        ]) as u8;
        if buf[0] == 0x15 {
            buf[0] = r | 0x20; // unknown opcode
        }
        let mut len = match buf[0] {
            0x01 | 0x02 | 0x04 => 4 - (buf[0] == 1) as usize,
            0x03 | 0x0B => 4,
            0x06 => 3,
            0x07 => 3,
            0x08 | 0x09 | 0x05 | 0x0E => 2,
            0x0C => 7,
            0x0D => 3,
            0x0F | 0x10 => 3 + self.rng.below(MAX_FRAME as u32 - 2) as usize,
            0x11 => 3,
            0x12 => 4,
            0x13 => 5,
            0x14 => 5,
            _ => 1,
        };
        if matches!(
            buf[0],
            0x04 | 0x06 | 0x07 | 0x0B | 0x0C | 0x0D | 0x0F | 0x10 | 0x12 | 0x13 | 0x14
        ) {
            buf[1] = lane;
        }
        if matches!(buf[0], 0x04 | 0x0C) && self.rng.percent(95) {
            buf[2] &= 3;
        }
        if buf[0] == 0x11 {
            (buf[1], buf[2]) = self.buffer_setup();
        }
        // Malformed frames: too short or too long.
        if self.rng.percent(6) {
            len = 1 + self.rng.below(MAX_FRAME as u32) as usize;
        }
        self.frame(&buf[..len]);
    }

    fn frame(&mut self, bytes: &[u8]) {
        self.ui &= !CS_N;
        self.idle(self.half);
        // A few frames drop chip select in the middle of a byte.
        let bits = bytes.len() as u32 * 8;
        let stop = if self.rng.percent(4) {
            self.rng.below(bits)
        } else {
            bits
        };
        let mut i = 0u32;
        while i < stop {
            let bit = (bytes[(i / 8) as usize] >> (7 - i % 8)) & 1;
            self.ui = (self.ui & !MOSI) | if bit != 0 { MOSI } else { 0 };
            self.idle(self.half);
            self.ui |= SCK;
            self.idle(self.half);
            self.ui &= !SCK;
            i += 1;
        }
        self.idle(self.half);
        self.ui |= CS_N;
        let gap = 1 + self.rng.below(6);
        self.idle(gap);
    }
}
