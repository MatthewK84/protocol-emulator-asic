# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""Load programs into the pin CPU from the Tiny Tapeout RP2350 demo board.

Runs on MicroPython with the Tiny Tapeout SDK v3. See host/README.md.

    import pe_loader
    chip = pe_loader.start("uart_tx.hex", lanes=1)
    chip.push(0, 0x41)

Everything except `start` and `BoardPort` is plain Python that talks to a port
object, so test/test_loader.py runs the same code against the RTL.
"""

import binascii
import time

PROJECT = "tt_um_matthewk84_dual_pin_cpu"
WORDS = 256
FIFO_DEPTH = 4
ID_MAGIC = 0xD2C2

# Bits of ui_in (info.yaml).
SCK = 0x01
CS_N = 0x02
MOSI = 0x04
RUN = 0x08

# Commands (src/pe_host.vh).
CMD_ID = 0x01
CMD_WR_IMEM = 0x02
CMD_RD_STAT = 0x05
CMD_TX_PUSH = 0x06
CMD_RX_POP = 0x07
CMD_START = 0x08
CMD_HALT = 0x09
CMD_ENG_RST = 0x0A
CMD_WR_CRC = 0x0C
CMD_RD_FAULT = 0x0E
CMD_TX_BURST = 0x0F
CMD_RX_BURST = 0x10
CMD_BUF_CFG = 0x11
CMD_RD_LEVEL = 0x12
CMD_WR_IMEM_LANE = 0x13
CMD_RD_IMEM_LANE = 0x14

# Status byte bits (src/pe_core.v).
BOTH = -1  # lane argument: the same program for both lanes
OFF = -1  # lane argument: no packet buffer
START_STEP = 8  # bytes in one step of the start level

STAT_RX_READY = 0x08  # lane 0; lane 1 is the next bit up


class LoaderError(Exception):
    """The chip did not answer as expected. Do not start the program."""


def parse_hex(text: str) -> list[int]:
    """Words of a .hex image from the assembler, padded with zeros to 256."""
    words: list[int] = [int(token, 16) for token in text.split()]
    if not words or len(words) > WORDS:
        raise LoaderError("image must hold 1 to 256 words, got %d" % len(words))
    if min(words) < 0 or max(words) > 0xFFFF:
        raise LoaderError("image has a word outside 16 bits")
    return words + [0] * (WORDS - len(words))


def image_crc(words: list[int]) -> int:
    """CRC-32 of the image, high byte of each word first."""
    data = bytearray()
    for word in words:
        data.append(word >> 8)
        data.append(word & 0xFF)
    return binascii.crc32(data) & 0xFFFFFFFF


class Chip:
    """The host SPI protocol of src/host_loader.v.

    `port` needs write(ui_byte), read() -> uo_byte, and wait(), which returns after
    at least five core clocks. That is the documented margin for every command.
    """

    def __init__(self, port: object) -> None:
        self.port = port
        self.ui: int = CS_N
        port.write(self.ui)
        port.wait()

    def _set(self, mask: int, high: bool) -> None:
        self.ui = (self.ui | mask) if high else (self.ui & ~mask)
        self.port.write(self.ui)

    def _byte(self, value: int) -> int:
        """Shift one byte each way, high bit first. MISO is read while SCK is high."""
        got: int = 0
        for shift in range(7, -1, -1):
            self._set(MOSI, bool((value >> shift) & 1))
            self.port.wait()
            self._set(SCK, True)
            self.port.wait()
            got = (got << 1) | (self.port.read() & 1)
            self._set(SCK, False)
        return got

    def command(self, data: list[int], reads: int = 0) -> list[int]:
        """Send one framed command and return `reads` response bytes."""
        self._set(CS_N, False)
        self.port.wait()
        for value in data:
            self._byte(value)
        answer: list[int] = [self._byte(0) for _ in range(reads)]
        self.port.wait()
        self._set(CS_N, True)
        self.port.wait()
        return answer

    def check_id(self) -> None:
        high, low = self.command([CMD_ID], 2)
        found: int = (high << 8) | low
        if found != ID_MAGIC:
            raise LoaderError("chip ID is %04X, expected %04X" % (found, ID_MAGIC))

    def read_word(self, lane: int, addr: int) -> int:
        """One word of the program memory that this lane runs from."""
        high, low = self.command([CMD_RD_IMEM_LANE, lane, addr], 2)
        return (high << 8) | low

    def write_word(self, addr: int, word: int, lane: int = BOTH) -> None:
        target: list[int] = [CMD_WR_IMEM] if lane == BOTH else [CMD_WR_IMEM_LANE, lane]
        self.command(target + [addr, word >> 8, word & 0xFF])

    def verify(self, words: list[int], lane: int = BOTH) -> int:
        """Read the program back. Returns the CRC-32 of what the chip holds.

        This drops RUN: while it is high the lanes own the memory address, and a read
        returns the wrong word.
        """
        self.run(False)
        for copy in (0, 1) if lane == BOTH else (lane,):
            self._verify_copy(words, copy)
        return image_crc(words)

    def _verify_copy(self, words: list[int], lane: int) -> None:
        held: list[int] = [self.read_word(lane, addr) for addr in range(WORDS)]
        bad: list[int] = [i for i in range(WORDS) if held[i] != words[i]]
        if bad:
            first: int = bad[0]
            raise LoaderError(
                "lane %d: %d of 256 words differ, first at %d: wrote %04X, read %04X"
                % (lane, len(bad), first, words[first], held[first])
            )
        if image_crc(held) != image_crc(words):
            raise LoaderError("read-back CRC does not match the image")

    def load(self, words: list[int], lane: int = BOTH) -> int:
        """Stop both lanes, write all 256 words, and verify them.

        Give a lane to load only its own program memory. Lane 0 starts at address 0 and
        lane 1 at address 128 of its own memory. Every word is written, zeros included, because the SRAM powers up with
        arbitrary contents. Lanes stay halted and RUN stays low.
        """
        if len(words) != WORDS:
            raise LoaderError("load needs 256 words, got %d" % len(words))
        self.run(False)
        self.command([CMD_HALT, 3])
        self.check_id()
        for addr in range(WORDS):
            self.write_word(addr, words[addr], lane)
        crc: int = self.verify(words, lane)
        self.command([CMD_ENG_RST])
        return crc

    def write_crc(self, lane: int, poly: int, init: int, xor: int, flags: int) -> None:
        """CRC setup. Values are listed in docs/framing-latency.md."""
        for field, word in enumerate((poly, init, xor, flags)):
            data: list[int] = [(word >> shift) & 0xFF for shift in (24, 16, 8, 0)]
            self.command([CMD_WR_CRC, lane, field] + data)

    def start(self, lanes: int) -> None:
        """Start lanes by mask: 1 for lane 0, 2 for lane 1, 3 for both."""
        self.command([CMD_START, lanes])
        self.run(True)

    def run(self, on: bool) -> None:
        self._set(RUN, on)
        self.port.wait()

    def push(self, lane: int, value: int) -> None:
        """Queue one TX byte. The queue holds four; a push into a full one is lost.

        The chip reports that only as a sticky fault, so check `fault()` after a
        burst, or pace pushes to the program's bit rate.
        """
        self.command([CMD_TX_PUSH, lane, value])

    def pop(self, lane: int) -> int:
        """Next RX byte, or -1 if none is waiting."""
        status: int = self.command([CMD_RD_STAT], 1)[0]
        if not status & (STAT_RX_READY << lane):
            return -1
        return self.command([CMD_RX_POP, lane], 1)[0]

    def buffers(self, tx_lane: int = OFF, rx_lane: int = OFF, start_bytes: int = 0) -> None:
        """Put a 1,536-byte packet buffer in front of a lane's TX or RX queue.

        `start_bytes` holds a burst back until that many bytes are in, or the burst ends.
        A long 10 Mbps Ethernet frame needs 384. This empties both buffers.
        """
        if start_bytes % START_STEP or not 0 <= start_bytes <= 255 * START_STEP:
            raise LoaderError("start_bytes must be a multiple of 8 up to 2040")
        ctrl: int = 0
        if tx_lane != OFF:
            ctrl |= 0x01 | (tx_lane << 1)
        if rx_lane != OFF:
            ctrl |= 0x04 | (rx_lane << 3)
        self.command([CMD_BUF_CFG, ctrl, start_bytes // START_STEP])

    def send(self, lane: int, data: bytes) -> None:
        """Queue bytes in one burst. Bytes that do not fit are lost, see `fault()`."""
        self.command([CMD_TX_BURST, lane] + list(data))

    def receive(self, lane: int, count: int) -> bytes:
        """The next bytes in one burst. Zeros stand in for bytes that are not there yet."""
        return bytes(self.command([CMD_RX_BURST, lane], count))

    def waiting(self) -> tuple[int, bool]:
        """Bytes in the RX packet buffer, and whether it has been full since `buffers`."""
        high, low = self.command([CMD_RD_LEVEL, 1], 2)
        return ((high & 7) << 8) | low, bool(high & 0x80)

    def fault(self) -> int:
        """Bit 1 host, bit 2 lane 0, bit 3 lane 1. Zero when there is no fault."""
        return self.command([CMD_RD_FAULT], 1)[0]


class BoardPort:
    """ui_in and uo_out through the Tiny Tapeout SDK."""

    def __init__(self, tt: object, clock_hz: int) -> None:
        self.tt = tt
        # Five core clocks, rounded up. Zero skips the call: Python is slower.
        self.wait_us: int = 5000000 // clock_hz + 1 if clock_hz < 5000000 else 0

    def write(self, value: int) -> None:
        self.tt.ui_in.value = value

    def read(self) -> int:
        return int(self.tt.uo_out.value)

    def wait(self) -> None:
        if self.wait_us:
            time.sleep_us(self.wait_us)


def power_up(tt: object, clock_hz: int) -> Chip:
    """Select the tile and bring it to a known state.

    A tile that was deselected or unpowered has lost its program and settings. The
    reset is synchronous, so the clock has to run while reset is held.
    """
    getattr(tt.shuttle, PROJECT).enable()
    tt.uio_oe_pico.value = 0  # leave the protocol pins to the Pmod
    tt.ui_in.value = CS_N
    tt.clock_project_PWM(clock_hz)
    tt.reset_project(True)
    time.sleep_ms(1)
    tt.reset_project(False)
    time.sleep_ms(1)
    return Chip(BoardPort(tt, clock_hz))


def start(path: str, lanes: int = 1, clock_hz: int = 10000000) -> Chip:
    """Power up, load and verify an image, and start it. Repeat after any deselect."""
    from ttboard.demoboard import DemoBoard
    from ttboard.mode import RPMode

    with open(path) as source:
        words: list[int] = parse_hex(source.read())
    tt = DemoBoard.get()
    tt.mode = RPMode.ASIC_RP_CONTROL
    chip = power_up(tt, clock_hz)
    crc: int = chip.load(words)
    print("%s: 256 words verified, CRC-32 %08X" % (path, crc))
    chip.start(lanes)
    return chip
