//! Replays an RTL trace (`test/diff_cosim/core_trace.vh`) through the model and
//! compares every architectural field on every clock, with no slack.

#![forbid(unsafe_code)]

use crate::coverage::Coverage;
use crate::isa::IMEM_WORDS;
use crate::pktbuf::PktBuf;
use crate::sim::{BufCfg, CoreIn, Lane, Machine};
use std::io::BufRead;

const IN_FIELDS: usize = 19;
const LANE_FIELDS: usize = 8;
const STATE_NAMES: [&str; 5] = ["uo_out[7:2]", "uio_out", "uio_oe", "trig", "cycle_cnt"];
const LANE_NAMES: [&str; LANE_FIELDS] = [
    "pc", "regs", "flags", "tx_lvl", "rx_lvl", "crc", "wd", "ts_cap",
];
const BUF_NAMES: [&str; 3] = ["buf_cfg", "tx_buf", "rx_buf"];
const STATE_FIELDS: usize = 5 + 2 * LANE_FIELDS + BUF_NAMES.len();

pub struct Mismatch {
    pub line: usize,
    pub case: i64,
    pub signal: String,
    pub rtl: u64,
    pub model: u64,
    pub instr: [u16; 2],
}

pub struct CosimResult {
    pub cycles: usize,
    pub mismatch: Option<Mismatch>,
}

struct Row {
    load: i64,
    input: CoreIn,
    ena: bool,
    state: [u64; STATE_FIELDS],
    // An X in a field the RTL has not reset yet; only legal before reset.
    unknown: bool,
}

/// `images` holds one 256-word program per fuzz case; case `k` is selected when
/// the trace reports a back-door load of index `k`.
pub fn replay<R: BufRead>(
    reader: R,
    images: &[[u16; IMEM_WORDS]],
    cov: &mut Coverage,
) -> Result<CosimResult, String> {
    let first = images.first().ok_or("no program image")?;
    let mut m = Machine::new(*first);
    let mut seen_reset = false;
    let mut case = 0i64;
    let mut cycles = 0usize;
    for (n, line) in reader.lines().enumerate() {
        let line = line.map_err(|e| format!("trace read: {e}"))?;
        let row = parse_row(&line).map_err(|e| format!("trace line {}: {e}", n + 1))?;
        if seen_reset {
            if row.unknown {
                return Err(format!("trace line {}: X after reset", n + 1));
            }
            if let Some((i, model)) = first_difference(&row.state, &model_state(&m, row.ena)) {
                let mismatch = Some(Mismatch {
                    line: n + 1,
                    case,
                    signal: field_name(i),
                    rtl: row.state[i],
                    model,
                    instr: [
                        m.imem[0][m.lane[0].pc as usize],
                        m.imem[1][m.lane[1].pc as usize],
                    ],
                });
                return Ok(CosimResult { cycles, mismatch });
            }
        }
        if row.load >= 0 {
            case = row.load;
            let image = images
                .get(case as usize)
                .ok_or_else(|| format!("trace names missing image {case}"))?;
            m.imem = [*image; 2];
        }
        cov.observe(&m, &row.input);
        m.tick(&row.input);
        cov.after(&m);
        seen_reset |= !row.input.rst_n;
        cycles += 1;
    }
    Ok(CosimResult {
        cycles,
        mismatch: None,
    })
}

fn field_name(i: usize) -> String {
    if i < STATE_NAMES.len() {
        return STATE_NAMES[i].to_string();
    }
    let k = i - STATE_NAMES.len();
    if k >= 2 * LANE_FIELDS {
        return BUF_NAMES[k - 2 * LANE_FIELDS].to_string();
    }
    format!("lane{}.{}", k / LANE_FIELDS, LANE_NAMES[k % LANE_FIELDS])
}

fn first_difference(
    rtl: &[u64; STATE_FIELDS],
    model: &[u64; STATE_FIELDS],
) -> Option<(usize, u64)> {
    (0..STATE_FIELDS)
        .find(|&i| rtl[i] != model[i])
        .map(|i| (i, model[i]))
}

fn model_state(m: &Machine, ena: bool) -> [u64; STATE_FIELDS] {
    let mut s = [0u64; STATE_FIELDS];
    // Pins are gated combinationally by ena alone; reset clears their registers.
    if ena {
        s[0] = uo_high(m);
        s[1] = ((m.lane[1].pin_out << 4) | m.lane[0].pin_out) as u64;
        s[2] = ((m.lane[1].pin_oe << 4) | m.lane[0].pin_oe) as u64;
    }
    s[3] = m.trig as u64;
    s[4] = m.cycle as u64;
    let mut li = 0usize;
    while li < 2 {
        let base = STATE_NAMES.len() + li * LANE_FIELDS;
        let l = &m.lane[li];
        s[base] = l.pc as u64;
        s[base + 1] = m.pack_regs(li);
        s[base + 2] = flags(l);
        s[base + 3] = m.tx[li].len as u64;
        s[base + 4] = m.rx[li].len as u64;
        s[base + 5] = l.crc as u64;
        s[base + 6] = l.wd as u64;
        s[base + 7] = l.ts as u64;
        li += 1;
    }
    let base = STATE_NAMES.len() + 2 * LANE_FIELDS;
    s[base] = buf_cfg(&m.buf_cfg);
    s[base + 1] = buf_state(&m.tx_buf);
    s[base + 2] = buf_state(&m.rx_buf);
    s
}

fn buf_cfg(c: &BufCfg) -> u64 {
    (c.filled as u64) << 13
        | (c.clear as u64) << 12
        | (c.rx_lane as u64) << 11
        | (c.rx_on as u64) << 10
        | (c.tx_lane as u64) << 9
        | (c.tx_on as u64) << 8
        | c.start as u64
}

fn buf_state(b: &PktBuf) -> u64 {
    (b.open as u64) << 21
        | (b.reading as u64) << 20
        | (b.out.is_some() as u64) << 19
        | (b.out_data as u64) << 11
        | b.stored as u64
}

fn flags(l: &Lane) -> u64 {
    l.halted as u64 | (l.fault as u64) << 1 | (l.tmo as u64) << 2 | (l.cutthru as u64) << 3
}

fn uo_high(m: &Machine) -> u64 {
    m.lane[0].halted as u64
        | (m.lane[1].halted as u64) << 1
        | (m.host_rx_ready(0) as u64) << 2
        | (m.host_rx_ready(1) as u64) << 3
        | ((m.trig != 0) as u64) << 4
        | ((m.cycle >> 8) as u64 & 1) << 5
}

fn parse_row(line: &str) -> Result<Row, String> {
    let (inputs, state) = line.split_once('|').ok_or("missing separator")?;
    let mut toks = inputs.split_whitespace();
    let load = toks.next().and_then(|t| t.parse().ok()).unwrap_or(-1);
    let mut raw = [0u64; IN_FIELDS];
    let mut n = 1usize;
    while n < IN_FIELDS {
        let tok = toks.next().ok_or("too few input fields")?;
        let radix = if matches!(n, 1 | 4 | 5 | 14 | 16) {
            2
        } else {
            16
        };
        // Strobe payloads are X until first written; the strobe itself gates use.
        raw[n] = u64::from_str_radix(tok, radix).unwrap_or(0);
        n += 1;
    }
    let mut row = Row {
        load,
        input: core_in(&raw),
        ena: raw[16] != 0,
        state: [0; STATE_FIELDS],
        unknown: false,
    };
    let mut toks = state.split_whitespace();
    n = 0;
    while n < STATE_FIELDS {
        let tok = toks.next().ok_or("too few state fields")?;
        let value = u64::from_str_radix(tok, 16);
        row.unknown |= value.is_err();
        row.state[n] = value.unwrap_or(0);
        n += 1;
    }
    Ok(row)
}

fn core_in(raw: &[u64; IN_FIELDS]) -> CoreIn {
    let strobe = |bit: u32| (raw[4] >> bit) & 1 != 0;
    let lane = |bit: u32| ((raw[5] >> bit) & 1) as usize;
    let mask = ((raw[5] >> 5) & 3) as u8;
    CoreIn {
        rst_n: raw[1] != 0,
        ui: raw[2] as u8,
        uio: raw[3] as u8,
        tx_push: strobe(0).then(|| (lane(0), raw[6] as u8)),
        rx_pop: strobe(1).then(|| lane(1)),
        start: if strobe(2) { mask } else { 0 },
        halt: if strobe(3) { mask } else { 0 },
        eng_rst: strobe(4),
        crc_we: strobe(5).then(|| (lane(2), raw[7] as u8, raw[8] as u32)),
        edge_we: strobe(6).then(|| (lane(3), raw[9] as u8)),
        cfg_we: strobe(7).then(|| (lane(4), raw[10] as u8, raw[11] as u8)),
        imem_we: (raw[4] >> 8 & 3 != 0).then(|| {
            let copies = (raw[4] >> 8 & 3) as u8;
            (copies, raw[12] as u8, raw[13] as u16)
        }),
        tx_flush: strobe(10),
        buf_cfg: strobe(11).then(|| (raw[17] as u8, raw[18] as u8)),
        host_op: (raw[14] != 0).then_some(raw[15] as u8),
    }
}
