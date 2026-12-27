//! Functional coverage gathered while the model replays an RTL trace.

#![forbid(unsafe_code)]

use crate::isa::*;
use crate::sim::*;

const HOST_NAMES: [&str; HOST_OPS] = [
    "nop",
    "id",
    "wr_imem",
    "rd_imem",
    "wr_cfg",
    "rd_stat",
    "tx_push",
    "rx_pop",
    "start",
    "halt",
    "eng_rst",
    "rd_ts",
    "wr_crc",
    "wr_edge",
    "rd_fault",
    "tx_burst",
    "rx_burst",
    "buf_cfg",
    "rd_level",
    "wr_imem_lane",
    "rd_imem_lane",
    "illegal",
];
const HOST_OPS: usize = 22;
const OP_NAMES: [&str; 20] = [
    "nop", "set", "out", "oe", "in", "wait", "delay", "ldi", "mov", "alu", "jmp", "djnz", "fifo",
    "trig", "crc", "tscap", "sync", "halt", "cfg", "get",
];
const SUB: usize = 8;
/// Legal sub-operations per opcode: one bin each, starting at index 0.
const SUB_COUNT: [usize; 20] = [1, 1, 1, 1, 1, 4, 1, 1, 1, 8, 8, 1, 2, 2, 4, 1, 6, 1, 3, 8];

/// Bins that must be hit for the CI gate, beyond opcodes and host strobes.
const EVENT_NAMES: [&str; EVENTS] = [
    "jmp_taken",
    "jmp_not_taken",
    "djnz_taken",
    "djnz_not_taken",
    "stall_event_exit",
    "stall_watchdog_exit",
    "tx_fifo_full",
    "rx_fifo_full",
    "tx_pop_empty_stall",
    "crc_residue_zero",
    "crc_residue_nonzero",
    "cross_lane_trigger",
    "ext_trigger",
    "fault",
    "single_step",
    "run_paused",
    "reset_while_running",
    "stuff_drop",
    "stuff_error",
    "manchester_violation",
    "tx_buf_held",
    "tx_buf_flushed",
    "tx_buf_start_level",
    "rx_buf_byte",
    "rx_buf_backlog",
    "buf_cleared_with_data",
    "lane_programs_differ",
];
const EVENTS: usize = 27;

pub struct Coverage {
    pub ops: [[u64; SUB]; 20],
    pub illegal: u64,
    pub host: [u64; HOST_OPS],
    pub events: [u64; EVENTS],
    pub cycles: u64,
    before: [Lane; 2],
    exec: [Option<u16>; 2],
}

impl Default for Coverage {
    fn default() -> Self {
        Self::new()
    }
}

impl Coverage {
    pub fn new() -> Self {
        Self {
            ops: [[0; SUB]; 20],
            illegal: 0,
            host: [0; HOST_OPS],
            events: [0; EVENTS],
            cycles: 0,
            before: [Lane::reset(0), Lane::reset(128)],
            exec: [None; 2],
        }
    }

    fn hit(&mut self, name: &str, when: bool) {
        if !when {
            return;
        }
        if let Some(i) = EVENT_NAMES.iter().position(|n| *n == name) {
            self.events[i] += 1;
        }
    }

    /// Record what the next edge is about to do.
    pub fn observe(&mut self, m: &Machine, ci: &CoreIn) {
        self.before = m.lane;
        self.exec = [None; 2];
        self.cycles += 1;
        let running = !m.lane[0].halted || !m.lane[1].halted;
        self.hit("reset_while_running", !ci.rst_n && running);
        if !ci.rst_n {
            return;
        }
        if let Some(op) = ci.host_op {
            self.host[(op as usize).min(HOST_OPS - 1)] += 1;
        }
        let run = (ci.ui >> 3) & 1 != 0;
        let rising = (ci.ui >> 4) & 1 != 0 && !m.step_d;
        let window = rising || (m.step_d && !m.step_d2);
        self.hit("single_step", window && !run && m.fetch_valid && running);
        self.hit("run_paused", !run && !window && running);
        self.hit("ext_trigger", (ci.ui >> 5) & 1 != 0);
        self.hit("tx_fifo_full", m.tx[0].full() || m.tx[1].full());
        self.hit("rx_fifo_full", m.rx[0].full() || m.rx[1].full());
        self.buffers(m, ci);
        let mut li = 0usize;
        while li < 2 {
            let l = &m.lane[li];
            let held = ci.eng_rst || ((ci.halt | ci.start) >> li) & 1 != 0;
            let go = (run || window) && m.fetch_valid && !l.halted && !held;
            if go && l.state == ST_EXEC {
                self.instruction(li, m.imem[li][l.pc as usize]);
            }
            li += 1;
        }
    }

    fn buffers(&mut self, m: &Machine, ci: &CoreIn) {
        let cfg = &m.buf_cfg;
        let waiting = cfg.tx_on && !m.tx_buf.open && m.tx_buf.stored > 0;
        let enough = m.tx_buf.stored / 8 >= cfg.start as usize;
        self.hit("tx_buf_held", waiting && !enough);
        self.hit("tx_buf_flushed", waiting && !enough && ci.tx_flush);
        self.hit("tx_buf_start_level", waiting && enough && cfg.start > 0);
        self.hit("rx_buf_byte", cfg.rx_on && ci.rx_pop == Some(cfg.rx_lane));
        self.hit("rx_buf_backlog", m.rx_buf.stored > FIFO_DEPTH);
        let holding = m.tx_buf.level() + m.rx_buf.level() > 0;
        self.hit("buf_cleared_with_data", cfg.clear && holding);
        self.hit("lane_programs_differ", m.imem[0] != m.imem[1]);
    }

    fn instruction(&mut self, li: usize, word: u16) {
        self.exec[li] = Some(word);
        let op = opcode(word) as usize;
        if op >= self.ops.len() {
            self.illegal += 1;
            return;
        }
        self.ops[op][sub_op(op as u8, word)] += 1;
    }

    /// Record what the edge did.
    pub fn after(&mut self, m: &Machine) {
        let mut li = 0usize;
        while li < 2 {
            self.lane_after(li, m);
            li += 1;
        }
    }

    fn lane_after(&mut self, li: usize, m: &Machine) {
        let was = self.before[li];
        let now = m.lane[li];
        self.hit("fault", now.fault && !was.fault);
        let stalled = matches!(was.state, ST_WAIT | ST_FIFO | ST_TRIG | ST_SYNC);
        let left = stalled && now.state == ST_EXEC && now.pc != was.pc;
        self.hit("stall_event_exit", left && !now.tmo);
        self.hit("stall_watchdog_exit", left && now.tmo);
        self.hit(
            "cross_lane_trigger",
            left && !now.tmo && was.state == ST_TRIG && self.before[1 - li].state != ST_HALT,
        );
        self.hit("stuff_drop", now.es.drop && !was.es.drop);
        self.hit("stuff_error", now.es.err && !was.es.err);
        let word = match self.exec[li] {
            Some(w) => w,
            None => return,
        };
        let seq = was.pc.wrapping_add(1);
        match opcode(word) {
            OP_JMP => {
                self.hit("jmp_taken", now.pc != seq);
                self.hit("jmp_not_taken", now.pc == seq);
            }
            OP_DJNZ => {
                self.hit("djnz_taken", now.pc != seq);
                self.hit("djnz_not_taken", now.pc == seq);
            }
            OP_FIFO => self.hit("tx_pop_empty_stall", now.state == ST_FIFO && now.fifo_pull),
            OP_CRC => {
                let read = (word >> 9) & 3 == 3;
                self.hit("crc_residue_zero", read && was.crc == 0);
                self.hit("crc_residue_nonzero", read && was.crc != 0);
            }
            OP_SYNC => {
                let man = (word >> 8) & 7 == 4;
                self.hit("manchester_violation", man && now.regs[0] & 2 != 0);
            }
            _ => {}
        }
    }

    /// Call `f(kind, name, hits)` for every bin.
    pub fn each_bin(&self, mut f: impl FnMut(&str, &str, u64)) {
        let mut op = 0usize;
        while op < OP_NAMES.len() {
            self.each_sub(op, &mut f);
            op += 1;
        }
        f("op", "illegal", self.illegal);
        let mut i = 0usize;
        while i < HOST_OPS {
            f("host", HOST_NAMES[i], self.host[i]);
            i += 1;
        }
        i = 0;
        while i < EVENTS {
            f("event", EVENT_NAMES[i], self.events[i]);
            i += 1;
        }
    }

    fn each_sub(&self, op: usize, f: &mut impl FnMut(&str, &str, u64)) {
        if SUB_COUNT[op] == 1 {
            f("op", OP_NAMES[op], self.ops[op][0]);
            return;
        }
        let mut sub = 0usize;
        while sub < SUB_COUNT[op] {
            f("op", &format!("{}.{sub}", OP_NAMES[op]), self.ops[op][sub]);
            sub += 1;
        }
    }

    /// Print the Markdown table and return the number of bins still at zero.
    pub fn report(&self) -> usize {
        let mut missing = 0usize;
        println!("| Coverage bin | Hits |\n| --- | --- |");
        self.each_bin(|kind, name, hits| {
            println!("| {kind} {name} | {hits} |");
            missing += (hits == 0) as usize;
        });
        missing
    }
}

fn sub_op(op: u8, word: u16) -> usize {
    match op {
        OP_WAIT | OP_CRC => ((word >> 9) & 3) as usize,
        OP_FIFO | OP_TRIG => ((word >> 10) & 1) as usize,
        OP_ALU | OP_JMP | OP_SYNC | OP_CFG => ((word >> 8) & 7) as usize,
        OP_GET => ((word >> 5) & 7) as usize,
        _ => 0,
    }
}
