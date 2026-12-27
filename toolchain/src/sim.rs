//! Cycle-exact model of `src/pe_core.v` below the host SPI decoder.
//!
//! One `tick` is one rising clock edge. Every register reads the values from
//! before the edge, so lane order never matters and no comparison slack is
//! needed against the RTL.

#![forbid(unsafe_code)]

use crate::isa::*;
use crate::pktbuf::{BufIn, PktBuf};

const MAX_CYCLES_HARD: u32 = 2_000_000;

pub const ST_HALT: u8 = 0;
pub const ST_EXEC: u8 = 1;
pub const ST_DELAY: u8 = 2;
pub const ST_WAIT: u8 = 3;
pub const ST_FIFO: u8 = 4;
pub const ST_TRIG: u8 = 5;
pub const ST_SYNC: u8 = 6;

/// Synchronized pins and decoded host strobes sampled by one clock edge.
#[derive(Clone, Copy, Default)]
pub struct CoreIn {
    pub rst_n: bool,
    pub ui: u8,
    pub uio: u8,
    pub tx_push: Option<(usize, u8)>,
    pub rx_pop: Option<usize>,
    pub start: u8,
    pub halt: u8,
    pub eng_rst: bool,
    pub crc_we: Option<(usize, u8, u32)>,
    pub edge_we: Option<(usize, u8)>,
    pub cfg_we: Option<(usize, u8, u8)>,
    /// Copies to write (bit per lane), address, word.
    pub imem_we: Option<(u8, u8, u16)>,
    /// End of a push command: no more bytes follow.
    pub tx_flush: bool,
    /// Packet buffer control bits and start level.
    pub buf_cfg: Option<(u8, u8)>,
    /// Host opcode byte as it is decoded. Observed for coverage only.
    pub host_op: Option<u8>,
}

#[derive(Clone, Copy)]
pub struct Fifo {
    pub mem: [u8; FIFO_DEPTH],
    pub len: usize,
}

impl Fifo {
    pub fn cleared() -> Self {
        Self {
            mem: [0; FIFO_DEPTH],
            len: 0,
        }
    }

    pub fn empty(&self) -> bool {
        self.len == 0
    }

    pub fn full(&self) -> bool {
        self.len >= FIFO_DEPTH
    }

    /// Push and pop qualify against the level before the edge, as the RTL does.
    pub fn edge(&mut self, push: Option<u8>, pop: bool) {
        let push = if self.full() { None } else { push };
        if pop && !self.empty() {
            let mut i = 1usize;
            while i < self.len {
                self.mem[i - 1] = self.mem[i];
                i += 1;
            }
            self.len -= 1;
        }
        if let Some(b) = push {
            self.mem[self.len] = b;
            self.len += 1;
        }
    }
}

impl Default for Fifo {
    fn default() -> Self {
        Self::cleared()
    }
}

#[derive(Clone, Copy)]
pub struct CrcCfg {
    pub poly: u32,
    pub init: u32,
    pub xor: u32,
    pub width: u8,
    pub refin: bool,
    pub refout: bool,
}

impl CrcCfg {
    pub fn reset() -> Self {
        Self {
            poly: 0x8005,
            init: 0xFFFF,
            xor: 0,
            width: 16,
            refin: false,
            refout: false,
        }
    }

    fn bits(&self) -> u32 {
        (self.width as u32).clamp(1, 32)
    }

    fn mask(&self) -> u32 {
        0xFFFF_FFFFu32 >> (32 - self.bits())
    }

    pub fn first(&self) -> u32 {
        self.init & self.mask()
    }

    pub fn next(&self, crc: u32, bit: u32) -> u32 {
        let out = if self.refin {
            crc & 1
        } else {
            (crc >> (self.bits() - 1)) & 1
        };
        let shifted = if self.refin { crc >> 1 } else { crc << 1 };
        let poly = if (out ^ bit) != 0 { self.poly } else { 0 };
        (shifted ^ poly) & self.mask()
    }

    pub fn output(&self, crc: u32) -> u32 {
        let v = crc & self.mask();
        let v = if self.refout {
            v.reverse_bits() >> (32 - self.bits())
        } else {
            v
        };
        v ^ (self.xor & self.mask())
    }
}

/// `pe_edge_sync`: per-clock edge/majority state and per-SYNC bit state.
#[derive(Clone, Copy, Default)]
pub struct EdgeSync {
    pub clear_q: bool,
    pub prev: bool,
    pub os_cnt: u8,
    pub os_ones: u8,
    pub maj: bool,
    pub nrzi_prev: bool,
    pub ones: u8,
    pub drop: bool,
    pub err: bool,
    pub man_phase: bool,
    pub man_first: bool,
}

impl EdgeSync {
    fn cleared() -> Self {
        Self {
            clear_q: true,
            ..Self::default()
        }
    }

    fn per_clock(&mut self, enable: bool, pin: bool, cfg: u8) {
        if self.clear_q {
            self.prev = false;
            self.os_cnt = 0;
            self.os_ones = 0;
            self.maj = false;
        } else if enable {
            let n = match cfg & 7 {
                0 => 1,
                1 => 2,
                2 => 4,
                _ => 8,
            };
            self.prev = pin;
            let sum = self.os_ones + pin as u8;
            if self.os_cnt + 1 >= n {
                self.maj = sum > n / 2;
                self.os_cnt = 0;
                self.os_ones = 0;
            } else {
                self.os_cnt += 1;
                self.os_ones = sum;
            }
        }
        self.clear_q = false;
    }

    fn nrzi(&mut self, pin: bool) -> u8 {
        let one = pin == self.nrzi_prev;
        self.nrzi_prev = pin;
        self.drop = self.ones >= 6;
        self.err = self.drop && one;
        self.ones = if one { (self.ones + 1).min(7) } else { 0 };
        one as u8
    }

    fn manchester(&mut self, pin: bool) -> u8 {
        let viol = self.man_phase && self.man_first == pin;
        self.man_phase = !self.man_phase;
        self.man_first = pin;
        ((viol as u8) << 1) | pin as u8
    }

    fn bit_clear(&mut self) {
        self.nrzi_prev = false;
        self.ones = 0;
        self.drop = false;
        self.err = false;
        self.man_phase = false;
        self.man_first = false;
    }
}

#[derive(Clone, Copy)]
pub struct Lane {
    pub pc: u8,
    pub regs: [u8; 8],
    pub pin_out: u8,
    pub pin_oe: u8,
    pub pin_prev: u8,
    pub halted: bool,
    pub fault: bool,
    pub tmo: bool,
    pub last_pin: bool,
    pub jmp_pin: u8,
    pub state: u8,
    pub delay_cnt: u16,
    pub wait_word: u16,
    pub fifo_pull: bool,
    pub trig_id: u8,
    pub trig_set: u8,
    pub trig_clr: u8,
    pub ts: u16,
    pub crc: u32,
    pub wd: u32,
    pub wd_armed: bool,
    pub cutthru: bool,
    pub sync_pin: u8,
    pub sync_wait: bool,
    pub es: EdgeSync,
}

impl Lane {
    pub fn reset(pc: u8) -> Self {
        Self {
            pc,
            regs: [0; 8],
            pin_out: 0,
            pin_oe: 0,
            pin_prev: 0,
            halted: true,
            fault: false,
            tmo: false,
            last_pin: false,
            jmp_pin: 0,
            state: ST_HALT,
            delay_cnt: 0,
            wait_word: 0,
            fifo_pull: false,
            trig_id: 0,
            trig_set: 0,
            trig_clr: 0,
            ts: 0,
            crc: 0,
            wd: 0,
            wd_armed: false,
            cutthru: false,
            sync_pin: 0,
            sync_wait: false,
            es: EdgeSync::cleared(),
        }
    }
}

/// Values a lane reads from the rest of the core before the edge.
#[derive(Clone, Copy)]
struct LaneIn {
    instr: u16,
    pins: u8,
    tx: Fifo,
    rx: Fifo,
    trig: u8,
    cycle: u16,
    crc: CrcCfg,
    // Flops that this same clock may overwrite; the instruction sees the old value.
    maj: bool,
    jmp_pin: u8,
    cutthru: bool,
}

/// FIFO strobes a lane raises during the cycle.
#[derive(Clone, Copy, Default)]
struct LaneOut {
    tx_pop: bool,
    rx_push: Option<u8>,
}

/// Packet buffer settings: which lane each buffer serves, if any.
#[derive(Clone, Copy, Default)]
pub struct BufCfg {
    pub tx_on: bool,
    pub tx_lane: usize,
    pub rx_on: bool,
    pub rx_lane: usize,
    pub start: u8,
    /// Both buffers empty themselves on the next edge.
    pub clear: bool,
    /// The RX buffer and its FIFO were both full at some point.
    pub filled: bool,
}

pub struct Machine {
    /// One program memory per lane.
    pub imem: [[u16; IMEM_WORDS]; 2],
    pub buf_cfg: BufCfg,
    pub tx_buf: PktBuf,
    pub rx_buf: PktBuf,
    pub lane: [Lane; 2],
    pub tx: [Fifo; 2],
    pub rx: [Fifo; 2],
    pub pin_in: [u8; 2],
    pub ext_trig: bool,
    pub trig: u8,
    pub cycle: u16,
    pub crc_cfg: [CrcCfg; 2],
    pub edge_cfg: [u8; 2],
    pub men: bool,
    pub fetch_valid: bool,
    pub step_d: bool,
    pub step_d2: bool,
}

impl Machine {
    /// Both lanes hold the same image.
    pub fn new(image: [u16; IMEM_WORDS]) -> Self {
        Self::with_images([image; 2])
    }

    pub fn with_images(imem: [[u16; IMEM_WORDS]; 2]) -> Self {
        Self {
            imem,
            buf_cfg: BufCfg::default(),
            tx_buf: PktBuf::reset(),
            rx_buf: PktBuf::reset(),
            lane: [Lane::reset(0), Lane::reset(128)],
            tx: [Fifo::cleared(); 2],
            rx: [Fifo::cleared(); 2],
            pin_in: [0; 2],
            ext_trig: false,
            trig: 0,
            cycle: 0,
            crc_cfg: [CrcCfg::reset(); 2],
            edge_cfg: [0; 2],
            men: false,
            fetch_valid: false,
            step_d: false,
            step_d2: false,
        }
    }

    pub fn start(&mut self, mask: u8) {
        let mut li = 0usize;
        while li < 2 {
            if (mask >> li) & 1 != 0 {
                self.lane[li].halted = false;
                self.lane[li].state = ST_EXEC;
            }
            li += 1;
        }
    }

    pub fn push_tx(&mut self, lane: usize, byte: u8) -> Result<(), String> {
        if lane > 1 {
            return Err("lane must be 0 or 1".to_string());
        }
        if self.tx[lane].full() {
            return Err("TX FIFO full".to_string());
        }
        self.tx[lane].edge(Some(byte), false);
        Ok(())
    }

    pub fn pop_rx(&mut self, lane: usize) -> Option<u8> {
        if lane > 1 || self.rx[lane].empty() {
            return None;
        }
        let b = self.rx[lane].mem[0];
        self.rx[lane].edge(None, true);
        Some(b)
    }

    /// Advance one clock with `HOST_RUN` high and no host traffic.
    pub fn step(&mut self) {
        self.fetch_valid = true;
        self.tick(&CoreIn {
            rst_n: true,
            ui: 0x08 | ((self.ext_trig as u8) << 5),
            uio: self.pin_in[0] | (self.pin_in[1] << 4),
            ..CoreIn::default()
        });
    }

    pub fn run(&mut self, cycles: u32) -> Result<u32, String> {
        if cycles > MAX_CYCLES_HARD {
            return Err("cycle bound exceeded".to_string());
        }
        let mut n = 0u32;
        while n < cycles {
            self.step();
            n += 1;
            if self.lane[0].halted && self.lane[1].halted && n > 1 {
                break;
            }
        }
        Ok(n)
    }

    /// One rising clock edge of the core.
    pub fn tick(&mut self, ci: &CoreIn) {
        if !ci.rst_n {
            let imem = self.imem;
            *self = Self::with_images(imem);
            return;
        }
        let step_now = (ci.ui >> 4) & 1 != 0;
        let window = (step_now && !self.step_d) || (self.step_d && !self.step_d2);
        let run_en = (ci.ui >> 3) & 1 != 0 || window;
        let lane_run = run_en && self.fetch_valid;
        self.set_uio(ci.uio);

        let trig_next = self.next_trig((ci.ui >> 5) & 1);
        let mut out = [LaneOut::default(); 2];
        let mut li = 0usize;
        while li < 2 {
            out[li] = self.lane_edge(li, ci, lane_run);
            li += 1;
        }
        self.trig = trig_next;
        self.fifo_edge(ci, &out);
        self.host_edge(ci, run_en);
        self.cycle = self.cycle.wrapping_add(1);
        self.fetch_valid = run_en;
        self.step_d2 = self.step_d;
        self.step_d = step_now;
        self.men = true;
    }

    fn next_trig(&self, ext: u8) -> u8 {
        let set = self.lane[0].trig_set | self.lane[1].trig_set | ext;
        let clr = self.lane[0].trig_clr | self.lane[1].trig_clr;
        (self.trig | set) & !clr & 0x0F
    }

    /// True while the RX buffer, not the FIFO, feeds the host for this lane.
    fn rx_buffered(&self, li: usize) -> bool {
        self.buf_cfg.rx_on && self.buf_cfg.rx_lane == li
    }

    /// What the host sees waiting for it from this lane.
    pub fn host_rx_ready(&self, li: usize) -> bool {
        if self.rx_buffered(li) {
            return self.rx_buf.out.is_some();
        }
        !self.rx[li].empty()
    }

    /// FIFOs and packet buffers move together: each side samples the other's old state.
    fn fifo_edge(&mut self, ci: &CoreIn, out: &[LaneOut; 2]) {
        let cfg = self.buf_cfg;
        let rx_ready = self.rx_buf.ready(cfg.rx_on, cfg.clear);
        let rx_front = self.rx[cfg.rx_lane];
        let tx_in = self.tx_buf_in(ci);
        let rx_in = BufIn {
            clear: cfg.clear,
            enable: cfg.rx_on,
            push: (!rx_front.empty()).then_some(rx_front.mem[0]),
            out_ready: ci.rx_pop == Some(cfg.rx_lane),
            ..BufIn::default()
        };
        self.buf_cfg_edge(ci, rx_ready, rx_front.full());
        let from_buf = self.tx_buf.out;
        let mut li = 0usize;
        while li < 2 {
            let push = if cfg.tx_on && cfg.tx_lane == li {
                from_buf
            } else {
                ci.tx_push.filter(|p| p.0 == li).map(|p| p.1)
            };
            let pop = if cfg.rx_on && cfg.rx_lane == li {
                rx_ready
            } else {
                ci.rx_pop == Some(li)
            };
            self.tx[li].edge(push, out[li].tx_pop);
            self.rx[li].edge(out[li].rx_push, pop);
            li += 1;
        }
        self.tx_buf.edge(&tx_in);
        self.rx_buf.edge(&rx_in);
    }

    fn tx_buf_in(&self, ci: &CoreIn) -> BufIn {
        let cfg = &self.buf_cfg;
        BufIn {
            clear: cfg.clear,
            enable: cfg.tx_on,
            start_level: cfg.start,
            flush: ci.tx_flush,
            push: ci.tx_push.filter(|p| p.0 == cfg.tx_lane).map(|p| p.1),
            out_ready: !self.tx[cfg.tx_lane].full(),
        }
    }

    fn buf_cfg_edge(&mut self, ci: &CoreIn, rx_ready: bool, rx_fifo_full: bool) {
        let old = self.buf_cfg;
        if let Some((ctrl, start)) = ci.buf_cfg {
            self.buf_cfg = BufCfg {
                tx_on: ctrl & 1 != 0,
                tx_lane: ((ctrl >> 1) & 1) as usize,
                rx_on: ctrl & 4 != 0,
                rx_lane: ((ctrl >> 3) & 1) as usize,
                start,
                clear: true,
                filled: false,
            };
            return;
        }
        self.buf_cfg.clear = false;
        self.buf_cfg.filled |= old.rx_on && !rx_ready && !old.clear && rx_fifo_full;
    }

    fn host_edge(&mut self, ci: &CoreIn, run_en: bool) {
        if let Some((l, field, word)) = ci.crc_we {
            let c = &mut self.crc_cfg[l & 1];
            match field {
                0 => c.poly = word,
                1 => c.init = word,
                2 => c.xor = word,
                _ => {
                    c.width = (word & 0x3F) as u8;
                    c.refin = (word >> 6) & 1 != 0;
                    c.refout = (word >> 7) & 1 != 0;
                }
            }
        }
        if let Some((l, v)) = ci.edge_we {
            self.edge_cfg[l & 1] = v;
        }
        if let Some((copies, addr, word)) = ci.imem_we {
            if !run_en && self.men {
                self.write_word(copies, addr, word);
            }
        }
    }

    fn write_word(&mut self, copies: u8, addr: u8, word: u16) {
        let at = addr as usize;
        if copies & 1 != 0 {
            self.imem[0][at] = word;
        }
        if copies & 2 != 0 {
            self.imem[1][at] = word;
        }
    }

    fn lane_edge(&mut self, li: usize, ci: &CoreIn, run: bool) -> LaneOut {
        if ci.eng_rst {
            self.lane[li] = Lane::reset(if li == 0 { 0 } else { 128 });
            return LaneOut::default();
        }
        let env = LaneIn {
            instr: self.imem[li][self.lane[li].pc as usize],
            pins: self.pin_in[li],
            tx: self.tx[li],
            rx: self.rx[li],
            trig: self.trig,
            cycle: self.cycle,
            crc: self.crc_cfg[li],
            maj: self.lane[li].es.maj,
            jmp_pin: self.lane[li].jmp_pin,
            cutthru: self.lane[li].cutthru,
        };
        let l = &mut self.lane[li];
        let sample = l.sync_pin;
        let sample_en = run && !l.halted;
        let edge = sample_en && pin(env.pins, sample) != l.es.prev;
        l.trig_set = 0;
        l.trig_clr = 0;
        if let Some((cl, idx, data)) = ci.cfg_we {
            if cl == li {
                l.config(idx, data);
            }
        }
        l.es.per_clock(sample_en, pin(env.pins, sample), self.edge_cfg[li]);
        let mut out = LaneOut::default();
        if (ci.halt >> li) & 1 != 0 {
            l.halted = true;
            l.state = ST_HALT;
        } else if (ci.start >> li) & 1 != 0 {
            l.halted = false;
            l.state = ST_EXEC;
        } else if sample_en {
            out = l.run_state(&env, edge);
        }
        l.pin_prev = env.pins;
        out
    }

    pub fn set_uio(&mut self, uio: u8) {
        self.pin_in[0] = uio & 0x0F;
        self.pin_in[1] = (uio >> 4) & 0x0F;
    }

    pub fn pack_regs(&self, li: usize) -> u64 {
        u64::from_le_bytes(self.lane[li].regs)
    }
}

impl Lane {
    fn config(&mut self, idx: u8, data: u8) {
        match idx {
            1 => self.jmp_pin = data & 3,
            2 => self.cutthru = data & 1 != 0,
            _ => {}
        }
    }

    fn run_state(&mut self, env: &LaneIn, edge: bool) -> LaneOut {
        match self.state {
            ST_HALT => LaneOut::default(),
            ST_DELAY => {
                if self.delay_cnt <= 1 {
                    self.resume();
                } else {
                    self.delay_cnt -= 1;
                }
                LaneOut::default()
            }
            ST_WAIT => {
                let hit = self.wait_hit(self.wait_word, env.pins);
                self.stall(hit);
                LaneOut::default()
            }
            ST_FIFO => {
                let out = self.fifo_go(env, self.fifo_pull);
                self.stall(out.tx_pop || out.rx_push.is_some());
                out
            }
            ST_TRIG => {
                self.stall((env.trig >> self.trig_id) & 1 != 0);
                LaneOut::default()
            }
            ST_SYNC => {
                self.stall(!self.sync_wait || edge);
                LaneOut::default()
            }
            _ => self.do_exec(env),
        }
    }

    fn resume(&mut self) {
        self.state = ST_EXEC;
        self.inc_pc();
    }

    /// Shared stall exit: the event wins over the watchdog.
    fn stall(&mut self, hit: bool) {
        if hit || (self.wd_armed && self.wd == 0) {
            self.tmo = !hit;
            self.resume();
        }
        if self.wd_armed && self.wd != 0 {
            self.wd -= 1;
        }
    }

    fn begin_stall(&mut self, state: u8) {
        let v = ((self.regs[REG_WDH as usize] as u32) << 8) | self.regs[REG_WDL as usize] as u32;
        self.wd = if v == 0 { 65536 } else { v };
        self.wd_armed = true;
        self.state = state;
    }

    fn do_exec(&mut self, env: &LaneIn) -> LaneOut {
        let ins = env.instr;
        let op = opcode(ins);
        let rd = ((ins >> 8) & 7) as usize;
        let rs = ((ins >> 5) & 7) as usize;
        let pin_id = ((ins >> 9) & 3) as u8;
        let val = (ins >> 8) & 1 != 0;
        let mut out = LaneOut::default();
        let mut next = true;
        match op {
            OP_NOP => {}
            OP_SET => self.pin_out = put(self.pin_out, pin_id, val),
            OP_OE => self.pin_oe = put(self.pin_oe, pin_id, val),
            OP_OUT => {
                let osr = self.regs[REG_OSR as usize];
                let bit = if val { osr & 0x80 } else { osr & 1 };
                self.pin_out = put(self.pin_out, pin_id, bit != 0);
                self.regs[REG_OSR as usize] = if val { osr << 1 } else { osr >> 1 };
            }
            OP_IN => {
                self.last_pin = pin(env.pins, pin_id);
                let isr = self.regs[REG_ISR as usize];
                let b = self.last_pin as u8;
                self.regs[REG_ISR as usize] = if val {
                    (isr << 1) | b
                } else {
                    (b << 7) | (isr >> 1)
                };
            }
            OP_WAIT => next = self.exec_wait(ins, env.pins),
            OP_DELAY => next = self.exec_delay(ins),
            OP_LDI => self.regs[rd] = (ins & 0xFF) as u8,
            OP_MOV => self.regs[rd] = self.regs[rs],
            OP_ALU => self.regs[rs] = self.alu(rd as u8, rs, (ins & 0x1F) as u8),
            OP_JMP => {
                next = !self.jmp_take(rd as u8, env);
                if !next {
                    self.pc = (ins & 0xFF) as u8;
                }
            }
            OP_DJNZ => {
                next = self.regs[rd] == 1;
                self.regs[rd] = self.regs[rd].wrapping_sub(1);
                if !next {
                    self.pc = (ins & 0xFF) as u8;
                }
            }
            OP_FIFO => (out, next) = self.exec_fifo(ins, env),
            OP_TRIG => next = self.exec_trig(ins),
            OP_CRC => self.exec_crc(ins, env),
            OP_TSCAP => self.ts = env.cycle,
            OP_SYNC => next = self.exec_sync(ins, env),
            OP_CFG => self.config(rd as u8, (ins & 0xFF) as u8),
            OP_GET => self.regs[rd] = self.get(rs as u8, env),
            _ => {
                self.fault |= op != OP_HALT;
                self.halted = true;
                self.state = ST_HALT;
                next = false;
            }
        }
        if next {
            self.inc_pc();
        }
        out
    }

    fn exec_wait(&mut self, ins: u16, pins: u8) -> bool {
        self.wait_word = ins;
        self.tmo = false;
        let hit = self.wait_hit(ins, pins);
        if !hit {
            self.begin_stall(ST_WAIT);
        }
        hit
    }

    fn exec_delay(&mut self, ins: u16) -> bool {
        let side = ins & (1 << 10) != 0;
        if !side && (ins >> 8) & 3 == 3 {
            self.fault = true;
            self.halted = true;
            self.state = ST_HALT;
            return false;
        }
        if side {
            self.pin_out = put(self.pin_out, ((ins >> 8) & 3) as u8, ins & 0x80 != 0);
        }
        let n = delay_value(ins, self.regs[REG_X as usize], self.regs[REG_Y as usize]);
        if n <= 1 {
            return true;
        }
        self.delay_cnt = n - 1;
        self.state = ST_DELAY;
        false
    }

    fn alu(&self, op: u8, r: usize, imm: u8) -> u8 {
        let a = self.regs[r];
        let y = self.regs[REG_Y as usize];
        let sh = if imm & 7 == 0 { 1 } else { imm & 7 };
        match op {
            0 => a << sh,
            1 => a >> sh,
            2 => a & y,
            3 => a | y,
            4 => a ^ y,
            5 => a.wrapping_add(imm),
            6 => a.wrapping_sub(imm),
            _ => !a,
        }
    }

    fn jmp_take(&self, cond: u8, env: &LaneIn) -> bool {
        let acc = self.regs[REG_ACC as usize];
        let p = pin(env.pins, env.jmp_pin);
        match cond {
            0 => true,
            1 => acc == 0,
            2 => acc != 0,
            3 => p,
            4 => !p,
            5 => self.tmo,
            6 => !self.tmo,
            _ => !env.tx.empty(),
        }
    }

    fn fifo_go(&mut self, env: &LaneIn, pull: bool) -> LaneOut {
        let mut out = LaneOut::default();
        if pull && !env.tx.empty() {
            self.regs[REG_OSR as usize] = env.tx.mem[0];
            out.tx_pop = true;
        } else if !pull && !env.rx.full() {
            out.rx_push = Some(self.regs[REG_ISR as usize]);
        }
        out
    }

    fn exec_fifo(&mut self, ins: u16, env: &LaneIn) -> (LaneOut, bool) {
        self.fifo_pull = ins & (1 << 10) != 0;
        let out = self.fifo_go(env, self.fifo_pull);
        let done = out.tx_pop || out.rx_push.is_some();
        if done || env.cutthru {
            self.tmo = !done;
            return (out, true);
        }
        self.begin_stall(ST_FIFO);
        (out, false)
    }

    fn exec_trig(&mut self, ins: u16) -> bool {
        let id = ((ins >> 8) & 3) as u8;
        if ins & (1 << 10) != 0 {
            self.trig_id = id;
            self.begin_stall(ST_TRIG);
            return false;
        }
        if ins & (1 << 7) != 0 {
            self.trig_clr = 1 << id;
        } else {
            self.trig_set = 1 << id;
        }
        true
    }

    fn exec_crc(&mut self, ins: u16, env: &LaneIn) {
        match (ins >> 9) & 3 {
            0 => self.crc = env.crc.first(),
            1 => {
                let bit = (self.regs[REG_ACC as usize] & 1) as u32;
                self.crc = env.crc.next(self.crc, bit);
            }
            2 => {
                let bit = pin(env.pins, ((ins >> 7) & 3) as u8) as u32;
                self.crc = env.crc.next(self.crc, bit);
            }
            _ => self.regs[REG_ACC as usize] = (env.crc.output(self.crc) & 0xFF) as u8,
        }
    }

    fn exec_sync(&mut self, ins: u16, env: &LaneIn) -> bool {
        let id = (ins & 3) as u8;
        self.sync_pin = id;
        let acc = match (ins >> 8) & 7 {
            0 => {
                self.es.clear_q = true;
                self.es.bit_clear();
                return true;
            }
            1 => {
                self.sync_wait = true;
                self.begin_stall(ST_SYNC);
                return false;
            }
            2 => self.es.nrzi(pin(env.pins, id)),
            3 => ((self.es.drop as u8) << 1) | self.es.err as u8,
            4 => self.es.manchester(pin(env.pins, id)),
            _ => env.maj as u8,
        };
        self.regs[REG_ACC as usize] = acc;
        true
    }

    fn get(&self, sel: u8, env: &LaneIn) -> u8 {
        let crc = env.crc.output(self.crc);
        match sel {
            0 => self.status(env),
            1 => (self.ts & 0xFF) as u8,
            2 => (self.ts >> 8) as u8,
            3 => (crc & 0xFF) as u8,
            4 => ((crc >> 8) & 0xFF) as u8,
            5 => ((crc >> 16) & 0xFF) as u8,
            6 => (crc >> 24) as u8,
            _ => ((env.rx.len as u8) << 4) | env.tx.len as u8,
        }
    }

    fn status(&self, env: &LaneIn) -> u8 {
        let flags = [
            self.regs[REG_ACC as usize] == 0,
            self.tmo,
            env.tx.empty(),
            env.tx.full(),
            env.rx.empty(),
            env.rx.full(),
            self.last_pin,
            self.fault,
        ];
        let mut v = 0u8;
        let mut i = 0usize;
        while i < flags.len() {
            v |= (flags[i] as u8) << i;
            i += 1;
        }
        v
    }

    fn wait_hit(&self, ins: u16, pins: u8) -> bool {
        let id = ((ins >> 7) & 3) as u8;
        let now = pin(pins, id);
        let prev = pin(self.pin_prev, id);
        match (ins >> 9) & 3 {
            0 => now == ((ins >> 6) & 1 != 0),
            1 => now && !prev,
            2 => !now && prev,
            _ => now != prev,
        }
    }

    fn inc_pc(&mut self) {
        self.pc = self.pc.wrapping_add(1);
    }
}

fn pin(pins: u8, id: u8) -> bool {
    (pins >> (id & 3)) & 1 != 0
}

fn put(pins: u8, id: u8, val: bool) -> u8 {
    (pins & !(1 << id)) | ((val as u8) << id)
}

fn delay_value(ins: u16, x: u8, y: u8) -> u16 {
    let or = |v: u16, zero: u16| if v == 0 { zero } else { v };
    if ins & (1 << 10) != 0 {
        return or(ins & 0x7F, 128);
    }
    match (ins >> 8) & 3 {
        0 => or(ins & 0xFF, 256),
        1 => or(x as u16, 256),
        2 => or(((y as u16) << 8) | x as u16, 65535),
        _ => 1,
    }
}
