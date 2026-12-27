//! `programs/jtag_idcode.s` against an independent IEEE 1149.1 TAP model.

mod common;

use common::{drive, load, Capture};

const IDCODE: u32 = 0x1D2C_2001;
const TCK: u8 = 1;
const TMS: u8 = 2;
const TDI: u8 = 4;
const TDO: u8 = 8;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Tap {
    Reset,
    Idle,
    SelectDr,
    CaptureDr,
    ShiftDr,
    Exit1Dr,
    PauseDr,
    Exit2Dr,
    UpdateDr,
    SelectIr,
    CaptureIr,
    ShiftIr,
    Exit1Ir,
    PauseIr,
    Exit2Ir,
    UpdateIr,
}

use Tap::*;

/// Figure 6-1 of the standard: (state, next if TMS = 0, next if TMS = 1).
const DIAGRAM: [(Tap, Tap, Tap); 16] = [
    (Reset, Idle, Reset),
    (Idle, Idle, SelectDr),
    (SelectDr, CaptureDr, SelectIr),
    (CaptureDr, ShiftDr, Exit1Dr),
    (ShiftDr, ShiftDr, Exit1Dr),
    (Exit1Dr, PauseDr, UpdateDr),
    (PauseDr, PauseDr, Exit2Dr),
    (Exit2Dr, ShiftDr, UpdateDr),
    (UpdateDr, Idle, SelectDr),
    (SelectIr, CaptureIr, Reset),
    (CaptureIr, ShiftIr, Exit1Ir),
    (ShiftIr, ShiftIr, Exit1Ir),
    (Exit1Ir, PauseIr, UpdateIr),
    (PauseIr, PauseIr, Exit2Ir),
    (Exit2Ir, ShiftIr, UpdateIr),
    (UpdateIr, Idle, SelectDr),
];

fn next(state: Tap, tms: bool) -> Tap {
    let row = DIAGRAM.iter().find(|r| r.0 == state).expect("state");
    if tms {
        row.2
    } else {
        row.1
    }
}

/// A target with an `ir_len`-bit IR. TDO moves on falling TCK, all else on rising.
struct Target {
    state: Tap,
    path: Vec<Tap>,
    ir_len: u32,
    opcode: u32,
    ir: u32,
    shift: u64,
    tdo: bool,
    pins: u8,
}

impl Target {
    fn new(ir_len: u32, opcode: u32) -> Target {
        Target {
            state: PauseDr, // anywhere: the probe has to reset it
            path: Vec::new(),
            ir_len,
            opcode,
            ir: 0,
            shift: 0,
            tdo: false,
            pins: 0,
        }
    }

    fn clock(&mut self, pins: u8) -> bool {
        let rise = pins & !self.pins & TCK != 0;
        let fall = !pins & self.pins & TCK != 0;
        self.pins = pins;
        if rise {
            let tdi = (pins & TDI != 0) as u64;
            match self.state {
                CaptureIr => self.shift = 1,
                ShiftIr => self.shift = (self.shift >> 1) | tdi << (self.ir_len - 1),
                CaptureDr if self.ir == self.opcode => self.shift = 0x4BA0_0477,
                CaptureDr => self.shift = 0,
                ShiftDr if self.ir == self.opcode => self.shift = (self.shift >> 1) | tdi << 31,
                ShiftDr => self.shift = tdi,
                _ => {}
            }
            if self.state == ShiftIr {
                self.ir = self.shift as u32;
            }
            self.state = next(self.state, pins & TMS != 0);
            self.path.push(self.state);
        }
        if fall && matches!(self.state, ShiftIr | ShiftDr) {
            self.tdo = self.shift & 1 != 0;
        }
        self.tdo
    }
}

fn word(bytes: &[u8]) -> u32 {
    assert_eq!(bytes.len(), 4, "{bytes:x?}");
    u32::from_le_bytes([bytes[0], bytes[1], bytes[2], bytes[3]])
}

#[test]
fn probe_walks_the_tap_and_reads_idcode() {
    // The IR lengths and opcodes of two common taps: a Cortex-M debug port (4 bits,
    // 1110) and a 7-series FPGA (6 bits, 001001). Then 5 and 8 bits.
    for (ir_len, opcode) in [(4u32, 0b1110u32), (6, 0b00_1001), (5, 1), (8, 0xFE)] {
        let mut target = Target::new(ir_len, opcode);
        let mut m = load("jtag_idcode.hex");
        m.start(1);
        let c = drive(
            &mut m,
            [&[ir_len as u8, opcode as u8], &[]],
            4000,
            |_, out| (target.clock(out & 7) as u8) * TDO,
        );
        assert!(c.halted);
        assert_eq!(word(&c.rx[0]), 0x4BA0_0477);
        let mut want = vec![Idle, SelectDr, SelectIr, CaptureIr];
        want.extend(vec![ShiftIr; ir_len as usize]);
        want.extend([Exit1Ir, UpdateIr, SelectDr, CaptureDr]);
        want.extend([ShiftDr; 32]);
        want.extend([Exit1Dr, UpdateDr, Idle]);
        // The first five clocks reset the TAP from an unknown state.
        assert_eq!(target.path[4], Reset);
        assert_eq!(target.path[5..], want, "IR length {ir_len}");
    }
}

#[test]
fn probe_changes_tms_and_tdi_only_while_tck_is_low() {
    let mut target = Target::new(4, 0b1110);
    let mut m = load("jtag_idcode.hex");
    m.start(1);
    let c = drive(&mut m, [&[4, 0b1110], &[]], 4000, |_, out| {
        (target.clock(out & 7) as u8) * TDO
    });
    for pair in c.pins.windows(2) {
        let moved = (pair[0] ^ pair[1]) & (TMS | TDI) != 0;
        assert!(!moved || (pair[0] | pair[1]) & TCK == 0);
    }
}

fn loopback(opcode: u8) -> Capture {
    let mut m = load("jtag_idcode.hex");
    m.start(3);
    drive(&mut m, [&[4, opcode], &[]], 4000, |_, out| {
        ((out & 7) << 4) | ((out >> 4) & TDO)
    })
}

#[test]
fn both_lanes_loop_back() {
    assert_eq!(word(&loopback(0b0001).rx[0]), IDCODE);
    // BYPASS: one zero, then the ones the probe shifts in.
    assert_eq!(word(&loopback(0b1111).rx[0]), 0xFFFF_FFFE);
}

/// Bit-bang TMS/TDI pairs into the target lane. Returns TDO, and whether it was
/// driven, just before every rising edge.
fn bang(steps: &[(bool, bool)]) -> Vec<(bool, bool)> {
    const PHASE: usize = 14;
    let mut m = load("jtag_idcode.hex");
    m.start(2);
    let clocks = 40 + steps.len() * 2 * PHASE;
    let c = drive(&mut m, [&[], &[]], clocks, |now, _| {
        let at = now.wrapping_sub(40);
        let step = steps
            .get(at / (2 * PHASE))
            .copied()
            .unwrap_or((false, false));
        let tck = at < clocks && at % (2 * PHASE) >= PHASE;
        (((tck as u8) * TCK) | ((step.0 as u8) * TMS) | ((step.1 as u8) * TDI)) << 4
    });
    (0..steps.len())
        .map(|i| 40 + 2 * PHASE * i + PHASE)
        .map(|t| (c.pins[t] & 0x80 != 0, c.oe[t] & 0x80 != 0))
        .collect()
}

#[test]
fn target_follows_a_pseudorandom_walk() {
    // Track the diagram alongside the lane and compare every bit it drives.
    let mut seed = 0x2F6E_2B1Du32;
    let mut state = Reset;
    let mut steps = vec![(true, true); 5];
    let mut seen = [false; 16];
    let mut path = vec![Reset; 5];
    while steps.len() < 4000 {
        seed ^= seed << 13;
        seed ^= seed >> 17;
        seed ^= seed << 5;
        // Favor shifting and pausing so that long scans happen.
        let tms = match state {
            ShiftDr | ShiftIr | PauseDr | PauseIr => seed.is_multiple_of(6),
            _ => seed & 0x100 != 0,
        };
        path.push(state);
        steps.push((tms, seed & 0x200 != 0));
        state = next(state, tms);
        seen[state as usize] = true;
    }
    assert!(seen.iter().all(|s| *s), "the walk must reach every state");
    let got = bang(&steps);
    let (mut ir, mut ir_shift, mut dr, mut bits) = (1u8, 0u8, 0u32, 0u32);
    for (i, (state, (_, tdi))) in path.iter().zip(&steps).enumerate() {
        let (tdo, driven) = got[i];
        assert_eq!(
            driven,
            matches!(state, ShiftDr | ShiftIr),
            "step {i} {state:?}"
        );
        match state {
            Reset => ir = 1,
            CaptureIr => (bits, ir_shift) = (0, 1),
            CaptureDr => dr = if ir == 1 { IDCODE } else { 0 },
            ShiftIr => {
                assert!(
                    bits > 3 || tdo == (bits == 0),
                    "step {i}: IR capture is 0001"
                );
                ir_shift = (ir_shift >> 1) | (*tdi as u8) << 3;
                bits += 1;
            }
            UpdateIr => ir = ir_shift,
            ShiftDr => {
                assert_eq!(tdo, dr & 1 != 0, "step {i} IR {ir:04b}");
                dr = if ir == 1 { dr >> 1 } else { *tdi as u32 };
            }
            _ => {}
        }
    }
}
