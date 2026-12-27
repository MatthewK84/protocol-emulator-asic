//! Cycle-exact model of `src/pe_pktbuf.v`: a byte queue in single-port memory with
//! one output byte in a register.

#![forbid(unsafe_code)]

pub const BUF_BYTES: usize = 1536;

/// Signals the buffer samples on one clock edge.
#[derive(Clone, Copy, Default)]
pub struct BufIn {
    pub clear: bool,
    pub enable: bool,
    pub start_level: u8,
    pub flush: bool,
    pub push: Option<u8>,
    pub out_ready: bool,
}

#[derive(Clone)]
pub struct PktBuf {
    mem: [u8; BUF_BYTES],
    wr: usize,
    rd: usize,
    /// Bytes in the memory, without the output register.
    pub stored: usize,
    /// A byte has left the memory and reaches the output register on the next edge.
    pub reading: bool,
    due: u8,
    pub open: bool,
    /// The output register: what the reader sees, if anything.
    pub out: Option<u8>,
    /// Last byte in the output register, kept after it has been taken.
    pub out_data: u8,
    awake: bool,
}

impl PktBuf {
    pub fn reset() -> Self {
        Self {
            mem: [0; BUF_BYTES],
            wr: 0,
            rd: 0,
            stored: 0,
            reading: false,
            due: 0,
            open: false,
            out: None,
            out_data: 0,
            awake: false,
        }
    }

    pub fn ready(&self, enable: bool, clear: bool) -> bool {
        enable && self.awake && !clear && self.stored != BUF_BYTES
    }

    pub fn level(&self) -> usize {
        self.stored + (self.reading || self.out.is_some()) as usize
    }

    /// One rising clock edge.
    pub fn edge(&mut self, i: &BufIn) {
        if i.clear {
            self.empty_out();
            self.awake = true;
            return;
        }
        let push = i.push.filter(|_| self.ready(i.enable, i.clear));
        let idle = !self.reading && self.out.is_none();
        let may_read = self.open || i.start_level == 0;
        let read = i.enable && self.awake && may_read && push.is_none() && idle && self.stored != 0;
        let drained = self.stored == 0 && idle;
        let enough = self.stored / 8 >= i.start_level as usize;
        self.open = !drained && (self.open || i.flush || enough);
        self.output_edge(i.out_ready);
        self.reading = read;
        if let Some(byte) = push {
            self.mem[self.wr] = byte;
            self.wr = (self.wr + 1) % BUF_BYTES;
            self.stored += 1;
        } else if read {
            self.due = self.mem[self.rd];
            self.rd = (self.rd + 1) % BUF_BYTES;
            self.stored -= 1;
        }
        self.awake = true;
    }

    fn output_edge(&mut self, out_ready: bool) {
        if self.reading {
            self.out = Some(self.due);
            self.out_data = self.due;
        } else if out_ready {
            self.out = None;
        }
    }

    fn empty_out(&mut self) {
        self.wr = 0;
        self.rd = 0;
        self.stored = 0;
        self.reading = false;
        self.open = false;
        self.out = None;
        self.out_data = 0;
    }
}
