//! Cycle-accurate dual-lane simulator matching the RTL execute rules.

#![forbid(unsafe_code)]

use crate::isa::*;

const MAX_CYCLES_HARD: u32 = 2_000_000;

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
    pub wait_mode: u8,
    pub wait_pin: u8,
    pub wait_pol: bool,
    pub fifo_pull: bool,
    pub trig_id: u8,
    pub ts: u16,
    pub crc: u32,
    pub wd: u32,
    pub cutthru: bool,
    pub sync_pin: u8,
    pub sync_wait: bool,
    pub es_prev: bool,
}

impl Lane {
    pub fn reset() -> Self {
        Self {
            pc: 0,
            regs: [0; 8],
            pin_out: 0,
            pin_oe: 0,
            pin_prev: 0,
            halted: true,
            fault: false,
            tmo: false,
            last_pin: false,
            jmp_pin: 0,
            state: 0,
            delay_cnt: 0,
            wait_mode: 0,
            wait_pin: 0,
            wait_pol: false,
            fifo_pull: false,
            trig_id: 0,
            ts: 0,
            crc: 0,
            wd: 0,
            cutthru: false,
            sync_pin: 0,
            sync_wait: false,
            es_prev: false,
        }
    }
}

pub struct Machine {
    pub imem: [u16; IMEM_WORDS],
    pub lane: [Lane; 2],
    pub tx: [[u8; FIFO_DEPTH]; 2],
    pub rx: [[u8; FIFO_DEPTH]; 2],
    pub tx_len: [usize; 2],
    pub rx_len: [usize; 2],
    pub pin_in: [u8; 2],
    pub trig: u8,
    pub cycle: u16,
    pub crc_poly: [u32; 2],
    pub crc_init: [u32; 2],
    pub crc_xor: [u32; 2],
    pub crc_width: [u8; 2],
    pub crc_refin: [bool; 2],
}

impl Machine {
    pub fn new(imem: [u16; IMEM_WORDS]) -> Self {
        Self {
            imem,
            lane: [
                {
                    let mut l = Lane::reset();
                    l.pc = 0;
                    l
                },
                {
                    let mut l = Lane::reset();
                    l.pc = 128;
                    l
                },
            ],
            tx: [[0; FIFO_DEPTH]; 2],
            rx: [[0; FIFO_DEPTH]; 2],
            tx_len: [0; 2],
            rx_len: [0; 2],
            pin_in: [0; 2],
            trig: 0,
            cycle: 0,
            crc_poly: [0x8005; 2],
            crc_init: [0xFFFF; 2],
            crc_xor: [0; 2],
            crc_width: [16; 2],
            crc_refin: [false; 2],
        }
    }

    pub fn start(&mut self, mask: u8) {
        if (mask & 1) != 0 {
            self.lane[0].halted = false;
            self.lane[0].state = 1;
        }
        if (mask & 2) != 0 {
            self.lane[1].halted = false;
            self.lane[1].state = 1;
        }
    }

    pub fn push_tx(&mut self, lane: usize, byte: u8) -> Result<(), String> {
        if lane > 1 {
            return Err("lane must be 0 or 1".to_string());
        }
        if self.tx_len[lane] >= FIFO_DEPTH {
            return Err("TX FIFO full".to_string());
        }
        let i = self.tx_len[lane];
        self.tx[lane][i] = byte;
        self.tx_len[lane] += 1;
        Ok(())
    }

    pub fn step(&mut self) {
        self.cycle = self.cycle.wrapping_add(1);
        self.step_lane(0);
        self.step_lane(1);
        self.lane[0].pin_prev = self.pin_in[0] & 0x0F;
        self.lane[1].pin_prev = self.pin_in[1] & 0x0F;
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

    fn step_lane(&mut self, li: usize) {
        if self.lane[li].halted {
            return;
        }
        match self.lane[li].state {
            2 => self.do_delay(li),
            3 => self.do_wait(li),
            4 => self.do_fifo_wait(li),
            5 => self.do_trig_wait(li),
            6 => self.do_sync(li),
            _ => self.do_exec(li),
        }
        self.sample_edge(li);
    }

    fn do_delay(&mut self, li: usize) {
        if self.lane[li].delay_cnt <= 1 {
            self.lane[li].state = 1;
            self.lane[li].pc = self.lane[li].pc.wrapping_add(1);
        } else {
            self.lane[li].delay_cnt -= 1;
        }
    }

    fn do_wait(&mut self, li: usize) {
        self.tick_wd(li);
        if self.wait_hit(li) {
            self.lane[li].tmo = false;
            self.lane[li].state = 1;
            self.lane[li].pc = self.lane[li].pc.wrapping_add(1);
        } else if self.lane[li].wd == 0 {
            self.lane[li].tmo = true;
            self.lane[li].state = 1;
            self.lane[li].pc = self.lane[li].pc.wrapping_add(1);
        }
    }

    fn do_fifo_wait(&mut self, li: usize) {
        self.tick_wd(li);
        if self.lane[li].fifo_pull && self.tx_len[li] > 0 {
            self.pull(li);
            self.lane[li].tmo = false;
            self.lane[li].state = 1;
            self.lane[li].pc = self.lane[li].pc.wrapping_add(1);
        } else if !self.lane[li].fifo_pull && self.rx_len[li] < FIFO_DEPTH {
            self.push_rx(li);
            self.lane[li].tmo = false;
            self.lane[li].state = 1;
            self.lane[li].pc = self.lane[li].pc.wrapping_add(1);
        } else if self.lane[li].wd == 0 {
            self.lane[li].tmo = true;
            self.lane[li].state = 1;
            self.lane[li].pc = self.lane[li].pc.wrapping_add(1);
        }
    }

    fn do_sync(&mut self, li: usize) {
        self.tick_wd(li);
        if !self.lane[li].sync_wait || self.edge_now(li) {
            self.lane[li].tmo = false;
            self.lane[li].sync_wait = false;
            self.lane[li].state = 1;
            self.lane[li].pc = self.lane[li].pc.wrapping_add(1);
        } else if self.lane[li].wd == 0 {
            self.lane[li].tmo = true;
            self.lane[li].sync_wait = false;
            self.lane[li].state = 1;
            self.lane[li].pc = self.lane[li].pc.wrapping_add(1);
        }
    }

    fn do_trig_wait(&mut self, li: usize) {
        self.tick_wd(li);
        let id = self.lane[li].trig_id;
        if (self.trig & (1 << id)) != 0 {
            self.lane[li].tmo = false;
            self.lane[li].state = 1;
            self.lane[li].pc = self.lane[li].pc.wrapping_add(1);
        } else if self.lane[li].wd == 0 {
            self.lane[li].tmo = true;
            self.lane[li].state = 1;
            self.lane[li].pc = self.lane[li].pc.wrapping_add(1);
        }
    }

    fn do_exec(&mut self, li: usize) {
        let pc = self.lane[li].pc as usize;
        let instr = self.imem[pc];
        let op = opcode(instr);
        if op > OP_GET {
            self.lane[li].fault = true;
            self.lane[li].halted = true;
            self.lane[li].state = 0;
            return;
        }
        match op {
            OP_NOP => self.inc_pc(li),
            OP_SET => {
                let pin = ((instr >> 9) & 3) as u8;
                let val = ((instr >> 8) & 1) as u8;
                self.set_pin_out(li, pin, val);
                self.inc_pc(li);
            }
            OP_OE => {
                let pin = ((instr >> 9) & 3) as u8;
                let val = ((instr >> 8) & 1) as u8;
                self.set_pin_oe(li, pin, val);
                self.inc_pc(li);
            }
            OP_OUT => self.exec_out(li, instr),
            OP_IN => self.exec_in(li, instr),
            OP_WAIT => self.exec_wait(li, instr),
            OP_DELAY => self.exec_delay(li, instr),
            OP_LDI => {
                let r = ((instr >> 8) & 7) as usize;
                self.lane[li].regs[r] = (instr & 0xFF) as u8;
                self.inc_pc(li);
            }
            OP_MOV => {
                let d = ((instr >> 8) & 7) as usize;
                let s = ((instr >> 5) & 7) as usize;
                self.lane[li].regs[d] = self.lane[li].regs[s];
                self.inc_pc(li);
            }
            OP_ALU => self.exec_alu(li, instr),
            OP_JMP => self.exec_jmp(li, instr),
            OP_DJNZ => self.exec_djnz(li, instr),
            OP_FIFO => self.exec_fifo(li, instr),
            OP_TRIG => self.exec_trig(li, instr),
            OP_CRC => self.exec_crc(li, instr),
            OP_TSCAP => {
                self.lane[li].ts = self.cycle;
                self.inc_pc(li);
            }
            OP_SYNC => self.exec_sync(li, instr),
            OP_HALT => {
                self.lane[li].halted = true;
                self.lane[li].state = 0;
            }
            OP_CFG => {
                let idx = ((instr >> 8) & 7) as u8;
                if idx == 1 {
                    self.lane[li].jmp_pin = (instr & 3) as u8;
                } else if idx == 2 {
                    self.lane[li].cutthru = (instr & 1) != 0;
                }
                self.inc_pc(li);
            }
            OP_GET => self.exec_get(li, instr),
            _ => {
                self.lane[li].fault = true;
                self.lane[li].halted = true;
            }
        }
    }

    fn exec_out(&mut self, li: usize, instr: u16) {
        let pin = ((instr >> 9) & 3) as u8;
        let msb = ((instr >> 8) & 1) != 0;
        let osr = self.lane[li].regs[REG_OSR as usize];
        if !msb {
            self.set_pin_out(li, pin, osr & 1);
            self.lane[li].regs[REG_OSR as usize] = osr >> 1;
        } else {
            self.set_pin_out(li, pin, (osr >> 7) & 1);
            self.lane[li].regs[REG_OSR as usize] = osr << 1;
        }
        self.inc_pc(li);
    }

    fn exec_in(&mut self, li: usize, instr: u16) {
        let pin = ((instr >> 9) & 3) as u8;
        let msb = ((instr >> 8) & 1) != 0;
        let sample = (self.pin_in[li] >> pin) & 1;
        self.lane[li].last_pin = sample != 0;
        let isr = self.lane[li].regs[REG_ISR as usize];
        if !msb {
            self.lane[li].regs[REG_ISR as usize] = (sample << 7) | (isr >> 1);
        } else {
            self.lane[li].regs[REG_ISR as usize] = (isr << 1) | sample;
        }
        self.inc_pc(li);
    }

    fn exec_wait(&mut self, li: usize, instr: u16) {
        self.lane[li].wait_mode = ((instr >> 9) & 3) as u8;
        self.lane[li].wait_pin = ((instr >> 7) & 3) as u8;
        self.lane[li].wait_pol = ((instr >> 6) & 1) != 0;
        if self.wait_hit_now(li, instr) {
            self.lane[li].tmo = false;
            self.inc_pc(li);
        } else {
            self.load_wd(li);
            self.lane[li].tmo = false;
            self.lane[li].state = 3;
        }
    }

    fn exec_delay(&mut self, li: usize, instr: u16) {
        let n = delay_value(instr, self.lane[li].regs[1], self.lane[li].regs[2]);
        if n <= 1 {
            self.inc_pc(li);
        } else {
            self.lane[li].delay_cnt = n - 1;
            self.lane[li].state = 2;
        }
    }

    fn exec_alu(&mut self, li: usize, instr: u16) {
        let op = ((instr >> 8) & 7) as u8;
        let r = ((instr >> 5) & 7) as usize;
        let imm = (instr & 0x1F) as u8;
        let a = self.lane[li].regs[r];
        let y = self.lane[li].regs[REG_Y as usize];
        let sh = if (imm & 7) == 0 { 1 } else { imm & 7 };
        self.lane[li].regs[r] = match op {
            0 => a.wrapping_shl(sh as u32),
            1 => a.wrapping_shr(sh as u32),
            2 => a & y,
            3 => a | y,
            4 => a ^ y,
            5 => a.wrapping_add(imm),
            6 => a.wrapping_sub(imm),
            _ => !a,
        };
        self.inc_pc(li);
    }

    fn exec_jmp(&mut self, li: usize, instr: u16) {
        let cond = ((instr >> 8) & 7) as u8;
        let addr = (instr & 0xFF) as u8;
        let acc = self.lane[li].regs[0];
        let pin = (self.pin_in[li] >> self.lane[li].jmp_pin) & 1;
        let take = match cond {
            0 => true,
            1 => acc == 0,
            2 => acc != 0,
            3 => pin != 0,
            4 => pin == 0,
            5 => self.lane[li].tmo,
            6 => !self.lane[li].tmo,
            _ => self.tx_len[li] != 0,
        };
        self.lane[li].pc = if take {
            addr
        } else {
            self.lane[li].pc.wrapping_add(1)
        };
    }

    fn exec_djnz(&mut self, li: usize, instr: u16) {
        let r = ((instr >> 8) & 7) as usize;
        let addr = (instr & 0xFF) as u8;
        let cur = self.lane[li].regs[r];
        self.lane[li].regs[r] = cur.wrapping_sub(1);
        self.lane[li].pc = if cur != 1 {
            addr
        } else {
            self.lane[li].pc.wrapping_add(1)
        };
    }

    fn exec_fifo(&mut self, li: usize, instr: u16) {
        let pull = (instr & (1 << 10)) != 0;
        self.lane[li].fifo_pull = pull;
        if pull && self.tx_len[li] > 0 {
            self.pull(li);
            self.inc_pc(li);
        } else if !pull && self.rx_len[li] < FIFO_DEPTH {
            self.push_rx(li);
            self.inc_pc(li);
        } else if self.lane[li].cutthru {
            self.lane[li].tmo = true;
            self.inc_pc(li);
        } else {
            self.load_wd(li);
            self.lane[li].state = 4;
        }
    }

    fn exec_sync(&mut self, li: usize, instr: u16) {
        let mode = ((instr >> 8) & 7) as u8;
        self.lane[li].sync_pin = (instr & 3) as u8;
        if mode == 0 {
            self.lane[li].es_prev = false;
            self.inc_pc(li);
        } else if mode == 1 {
            self.lane[li].sync_wait = true;
            self.load_wd(li);
            self.lane[li].state = 6;
        } else {
            let pin = (self.pin_in[li] >> self.lane[li].sync_pin) & 1;
            self.lane[li].regs[0] = pin;
            self.inc_pc(li);
        }
    }

    fn edge_now(&self, li: usize) -> bool {
        let pin = (self.pin_in[li] >> self.lane[li].sync_pin) & 1;
        (pin != 0) != self.lane[li].es_prev
    }

    fn sample_edge(&mut self, li: usize) {
        if self.lane[li].halted {
            return;
        }
        let pin = (self.pin_in[li] >> self.lane[li].sync_pin) & 1;
        self.lane[li].es_prev = pin != 0;
    }

    fn exec_trig(&mut self, li: usize, instr: u16) {
        let id = ((instr >> 8) & 3) as u8;
        if (instr & (1 << 10)) != 0 {
            self.lane[li].trig_id = id;
            self.load_wd(li);
            self.lane[li].state = 5;
        } else if (instr & (1 << 7)) != 0 {
            self.trig &= !(1 << id);
            self.inc_pc(li);
        } else {
            self.trig |= 1 << id;
            self.inc_pc(li);
        }
    }

    fn exec_crc(&mut self, li: usize, instr: u16) {
        match (instr >> 9) & 3 {
            0 => {
                let w = self.crc_width[li];
                let mask = width_mask(w);
                self.lane[li].crc = self.crc_init[li] & mask;
            }
            1 => self.crc_step(li, self.lane[li].regs[0] & 1),
            2 => {
                let pin = ((instr >> 7) & 3) as u8;
                let bit = (self.pin_in[li] >> pin) & 1;
                self.crc_step(li, bit);
            }
            _ => {
                let mask = width_mask(self.crc_width[li]);
                let v = (self.lane[li].crc ^ self.crc_xor[li]) & mask;
                self.lane[li].regs[0] = (v & 0xFF) as u8;
            }
        }
        self.inc_pc(li);
    }

    fn exec_get(&mut self, li: usize, instr: u16) {
        let d = ((instr >> 8) & 7) as usize;
        let sel = ((instr >> 5) & 7) as u8;
        let acc = self.lane[li].regs[0];
        let status = ((self.lane[li].fault as u8) << 7)
            | ((self.lane[li].last_pin as u8) << 6)
            | (((self.rx_len[li] >= FIFO_DEPTH) as u8) << 5)
            | (((self.rx_len[li] == 0) as u8) << 4)
            | (((self.tx_len[li] >= FIFO_DEPTH) as u8) << 3)
            | (((self.tx_len[li] == 0) as u8) << 2)
            | ((self.lane[li].tmo as u8) << 1)
            | ((acc == 0) as u8);
        let mask = width_mask(self.crc_width[li]);
        let crc = (self.lane[li].crc ^ self.crc_xor[li]) & mask;
        self.lane[li].regs[d] = match sel {
            0 => status,
            1 => (self.lane[li].ts & 0xFF) as u8,
            2 => (self.lane[li].ts >> 8) as u8,
            3 => (crc & 0xFF) as u8,
            4 => ((crc >> 8) & 0xFF) as u8,
            5 => ((crc >> 16) & 0xFF) as u8,
            6 => ((crc >> 24) & 0xFF) as u8,
            _ => ((self.rx_len[li] as u8) << 4) | (self.tx_len[li] as u8),
        };
        self.inc_pc(li);
    }

    fn crc_step(&mut self, li: usize, bit: u8) {
        let w = self.crc_width[li];
        let mask = width_mask(w);
        let crc = self.lane[li].crc & mask;
        let poly = self.crc_poly[li];
        if self.crc_refin[li] {
            let fb = ((crc & 1) as u8) ^ bit;
            let mut n = crc >> 1;
            if fb != 0 {
                n ^= poly;
            }
            self.lane[li].crc = n & mask;
        } else {
            let msb = if w == 0 {
                0
            } else {
                ((crc >> (w - 1)) & 1) as u8
            };
            let fb = msb ^ bit;
            let mut n = (crc << 1) & mask;
            if fb != 0 {
                n ^= poly;
            }
            self.lane[li].crc = n & mask;
        }
    }

    fn wait_hit(&self, li: usize) -> bool {
        let pin = self.lane[li].wait_pin;
        let now = (self.pin_in[li] >> pin) & 1;
        let prev = (self.lane[li].pin_prev >> pin) & 1;
        match self.lane[li].wait_mode {
            0 => (now != 0) == self.lane[li].wait_pol,
            1 => now == 1 && prev == 0,
            2 => now == 0 && prev == 1,
            _ => now != prev,
        }
    }

    fn wait_hit_now(&self, li: usize, instr: u16) -> bool {
        let mode = ((instr >> 9) & 3) as u8;
        let pin = ((instr >> 7) & 3) as u8;
        let pol = ((instr >> 6) & 1) != 0;
        let now = (self.pin_in[li] >> pin) & 1;
        let prev = (self.lane[li].pin_prev >> pin) & 1;
        match mode {
            0 => (now != 0) == pol,
            1 => now == 1 && prev == 0,
            2 => now == 0 && prev == 1,
            _ => now != prev,
        }
    }

    fn pull(&mut self, li: usize) {
        if self.tx_len[li] == 0 {
            return;
        }
        self.lane[li].regs[REG_OSR as usize] = self.tx[li][0];
        let mut i = 1usize;
        while i < self.tx_len[li] {
            self.tx[li][i - 1] = self.tx[li][i];
            i += 1;
        }
        self.tx_len[li] -= 1;
    }

    fn push_rx(&mut self, li: usize) {
        if self.rx_len[li] >= FIFO_DEPTH {
            return;
        }
        let i = self.rx_len[li];
        self.rx[li][i] = self.lane[li].regs[REG_ISR as usize];
        self.rx_len[li] += 1;
    }

    fn load_wd(&mut self, li: usize) {
        let v = ((self.lane[li].regs[7] as u32) << 8) | (self.lane[li].regs[6] as u32);
        self.lane[li].wd = if v == 0 { 65536 } else { v };
    }

    fn tick_wd(&mut self, li: usize) {
        if self.lane[li].wd != 0 {
            self.lane[li].wd -= 1;
        }
    }

    fn set_pin_out(&mut self, li: usize, pin: u8, val: u8) {
        if val != 0 {
            self.lane[li].pin_out |= 1 << pin;
        } else {
            self.lane[li].pin_out &= !(1 << pin);
        }
    }

    fn set_pin_oe(&mut self, li: usize, pin: u8, val: u8) {
        if val != 0 {
            self.lane[li].pin_oe |= 1 << pin;
        } else {
            self.lane[li].pin_oe &= !(1 << pin);
        }
    }

    fn inc_pc(&mut self, li: usize) {
        self.lane[li].pc = self.lane[li].pc.wrapping_add(1);
    }

    pub fn set_uio(&mut self, uio: u8) {
        self.pin_in[0] = uio & 0x0F;
        self.pin_in[1] = (uio >> 4) & 0x0F;
    }

    pub fn set_crc_width(&mut self, width: u8) {
        self.crc_width[0] = width;
        self.crc_width[1] = width;
    }

    pub fn pack_regs(&self, li: usize) -> u64 {
        let mut v = 0u64;
        let mut i = 8usize;
        while i > 0 {
            i -= 1;
            v = (v << 8) | (self.lane[li].regs[i] as u64);
        }
        v
    }
}

fn delay_value(ins: u16, x: u8, y: u8) -> u16 {
    if (ins & (1 << 10)) != 0 {
        let d = ins & 0x7F;
        if d == 0 {
            128
        } else {
            d
        }
    } else {
        match (ins >> 8) & 3 {
            0 => {
                if (ins & 0xFF) == 0 {
                    256
                } else {
                    ins & 0xFF
                }
            }
            1 => {
                if x == 0 {
                    256
                } else {
                    x as u16
                }
            }
            2 => {
                let v = ((y as u16) << 8) | (x as u16);
                if v == 0 {
                    65535
                } else {
                    v
                }
            }
            _ => 1,
        }
    }
}

fn width_mask(w: u8) -> u32 {
    if w >= 32 {
        0xFFFF_FFFF
    } else if w == 0 {
        1
    } else {
        (1u32 << w) - 1
    }
}
