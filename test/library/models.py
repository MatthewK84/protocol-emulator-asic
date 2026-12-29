# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""The device at the other end of each wire, written from its protocol and not from ours.

Every model keeps real time in microseconds and raises on a timing it would not accept.
"""

from __future__ import annotations

import zlib
from itertools import pairwise

from cocotb.triggers import SimTimeoutError, Timer, with_timeout
from cocotb.utils import get_sim_time

from library.bus import CLOCK_NS, Bus


def now_us() -> float:
    return get_sim_time("ns") / 1000


async def wait_us(duration: float) -> None:
    await Timer(round(duration * 1000), "ns")


class LedStrip:
    """WS2812B. Datasheet: 0 is 0.4 us high, 1 is 0.8 us high, both within 0.15 us."""

    def __init__(self, bus: Bus, pin: int) -> None:
        self.bus, self.pin = bus, pin
        self.bits: list[int] = []

    async def run(self) -> None:
        while True:
            await self.bus.edge(self.pin, 1)
            start = now_us()
            await self.bus.edge(self.pin, 0)
            width = now_us() - start
            assert abs(width - 0.4) <= 0.15 or abs(width - 0.8) <= 0.15, f"pulse {width:.3f} us"
            self.bits.append(1 if width > 0.6 else 0)

    def data(self) -> bytes:
        whole = len(self.bits) // 8
        return bytes(int("".join(map(str, self.bits[8 * i:8 * i + 8])), 2) for i in range(whole))


def crc8_maxim(data: bytes) -> int:
    crc = 0
    for byte in data:
        for i in range(8):
            mix = (crc ^ (byte >> i)) & 1
            crc = (crc >> 1) ^ (0x8C if mix else 0)
    return crc


class OneWireSensor:
    """DS18B20: reset and presence, READ ROM, SKIP ROM, and READ SCRATCHPAD."""

    READ_ROM, SKIP_ROM, READ_SCRATCHPAD = 0x33, 0xCC, 0xBE

    def __init__(self, bus: Bus, pin: int, serial: bytes, scratchpad: bytes) -> None:
        self.bus, self.pin = bus, pin
        self.replies = {
            self.READ_ROM: serial + bytes([crc8_maxim(serial)]),
            self.READ_SCRATCHPAD: scratchpad + bytes([crc8_maxim(scratchpad)]),
        }
        self.commands: list[int] = []
        self.bits: list[int] = []
        self.outgoing: list[int] = []

    async def run(self) -> None:
        while True:
            await self.bus.edge(self.pin, 0)
            if self.outgoing:
                await self._send_bit(self.outgoing.pop(0))
            else:
                await self._receive()

    async def _send_bit(self, bit: int) -> None:
        """Data is valid for 15 us after the controller pulls low."""
        if not bit:
            self.bus.drive("sensor", self.pin, 0)
        await wait_us(20)
        self.bus.drive("sensor", self.pin, None)
        await self.bus.until(self.pin, 1, 20)

    async def _receive(self) -> None:
        start = now_us()
        await self.bus.edge(self.pin, 1)
        width = now_us() - start
        if width >= 480:
            await self._presence()
        elif 1 <= width <= 15:
            self._store(1)
        elif 60 <= width <= 120:
            self._store(0)
        else:
            raise AssertionError(f"1-Wire low time {width:.1f} us")

    async def _presence(self) -> None:
        self.bits = []
        await wait_us(30)
        self.bus.drive("sensor", self.pin, 0)
        await wait_us(120)
        self.bus.drive("sensor", self.pin, None)

    def _store(self, bit: int) -> None:
        self.bits.append(bit)
        if len(self.bits) == 8:
            command = sum(b << i for i, b in enumerate(self.bits))
            self.commands.append(command)
            self.bits = []
            reply = self.replies.get(command, b"")
            self.outgoing = [(byte >> i) & 1 for byte in reply for i in range(8)]


class I2cMemory:
    """A 24C02-style register device at one address, with an optional clock stretch."""

    def __init__(self, bus: Bus, scl: int, sda: int, address: int, stretch_us: float = 0) -> None:
        self.bus, self.scl, self.sda = bus, scl, sda
        self.address, self.stretch_us = address, stretch_us
        self.memory = bytearray(range(256))
        self.pointer = 0
        self.starts = 0
        self.stops = 0

    async def run(self) -> None:
        started = await self._condition()
        while True:
            started = await self._transfer() if started else await self._condition()

    async def _condition(self) -> bool:
        """The next START (True) or STOP (False): SDA moves while SCL is high."""
        while True:
            before = (self.bus.level(self.scl), self.bus.level(self.sda))
            await self.bus.changed.wait()
            after = (self.bus.level(self.scl), self.bus.level(self.sda))
            if before[0] and after[0] and before[1] != after[1]:
                self.starts += after[1] == 0
                self.stops += after[1]
                return after[1] == 0

    async def _bit(self) -> int | None:
        """One data bit, or None if a START or STOP cut in. Leaves SCL low."""
        await self.bus.until(self.scl, 0, 100)
        await self.bus.edge(self.scl, 1)
        value = self.bus.level(self.sda)
        while self.bus.level(self.scl):
            await self.bus.changed.wait()
            if self.bus.level(self.scl) and self.bus.level(self.sda) != value:
                self.starts += value
                self.stops += 1 - value
                self.pending = value == 1
                return None
        return value

    async def _byte_in(self) -> int | None:
        value = 0
        for _ in range(8):
            bit = await self._bit()
            if bit is None:
                return None
            value = value << 1 | bit
        return value

    async def _put(self, value: int) -> None:
        """Hold one bit on SDA for a whole clock."""
        await wait_us(0.3)
        self.bus.drive("memory", self.sda, None if value else 0)
        await self.bus.until(self.scl, 1, 100)
        await self.bus.edge(self.scl, 0)

    async def _acknowledge(self) -> None:
        if self.stretch_us:
            self.bus.drive("memory", self.scl, 0)
            await wait_us(self.stretch_us)
            self.bus.drive("memory", self.sda, 0)
            await wait_us(0.3)
            self.bus.drive("memory", self.scl, None)
        await self._put(0)
        await wait_us(0.3)
        self.bus.drive("memory", self.sda, None)

    async def _transfer(self) -> bool:
        """One transfer after a START. Returns True if a repeated START ended it."""
        control = await self._byte_in()
        assert control is not None, "a START or STOP cut the address short"
        if control >> 1 != self.address:
            return await self._condition()
        await self._acknowledge()
        return await (self._read() if control & 1 else self._write())

    async def _write(self) -> bool:
        first = True
        while True:
            value = await self._byte_in()
            if value is None:
                return self.pending
            await self._acknowledge()
            if first:
                self.pointer = value
            else:
                self.memory[self.pointer] = value
                self.pointer = (self.pointer + 1) % 256
            first = False

    async def _read(self) -> bool:
        while True:
            value = self.memory[self.pointer]
            self.pointer = (self.pointer + 1) % 256
            for shift in range(7, -1, -1):
                await self._put((value >> shift) & 1)
            await wait_us(0.3)
            self.bus.drive("memory", self.sda, None)
            refused = await self._bit()
            if refused != 0:
                return await self._condition()


class SpiHost:
    """An outside SPI controller for one target. Mode 0 or 3, most significant bit first."""

    def __init__(self, bus: Bus, rate_mhz: float, idle: int) -> None:
        self.bus, self.idle = bus, idle
        self.half = 0.5 / rate_mhz
        bus.drive("host", 0, idle)
        bus.drive("host", 1, 0)
        bus.drive("host", 3, 1)

    async def exchange(self, data: bytes) -> bytes:
        """Data changes on the falling edge and is sampled on the rising edge."""
        self.bus.drive("host", 3, 0)
        await wait_us(self.half)
        reply = bytearray()
        for byte in data:
            value = 0
            for shift in range(7, -1, -1):
                self.bus.drive("host", 0, 0)
                self.bus.drive("host", 1, (byte >> shift) & 1)
                await wait_us(self.half)
                value = value << 1 | self.bus.level(2)
                self.bus.drive("host", 0, 1)
                await wait_us(self.half)
            reply.append(value)
        self.bus.drive("host", 0, self.idle)
        await wait_us(self.half)
        self.bus.drive("host", 3, 1)
        await wait_us(10)
        return bytes(reply)

    async def cut_off(self, clocks: int) -> None:
        """Select the target, send a few bits, and give up."""
        self.bus.drive("host", 3, 0)
        for _ in range(clocks):
            for level in (0, 1):
                self.bus.drive("host", 0, level)
                await wait_us(self.half)
        self.bus.drive("host", 0, self.idle)
        self.bus.drive("host", 3, 1)
        await wait_us(10)


class SwdTarget:
    """A Cortex-M debug port: line reset, DPIDR, CTRL/STAT, parity, and WAIT replies."""

    OK, WAIT = 0b001, 0b010
    JTAG_TO_SWD = 0xE79E

    def __init__(self, bus: Bus, idcode: int, waits: int = 0) -> None:
        self.bus = bus
        self.registers = {0: idcode, 1: 0}
        self.waits = waits
        self.ones = 0
        self.live = False
        self.history = 0
        self.selected = False   # a combined port wakes up as JTAG
        self.writes: list[tuple[int, int]] = []

    async def _sample(self) -> int:
        await self.bus.edge(0, 1)
        bit = self.bus.level(1)
        self.history = (self.history >> 1 | bit << 15) & 0xFFFF
        self.selected = self.selected or self.history == self.JTAG_TO_SWD
        return bit

    async def _send(self, value: int, count: int) -> None:
        """Drive a bit after each rising edge; the probe reads it before the next one."""
        for i in range(count):
            self.bus.drive("target", 1, (value >> i) & 1)
            await self.bus.edge(0, 1)

    async def run(self) -> None:
        while True:
            bit = await self._sample()
            if bit and not (self.live and self.ones == 0):
                self.ones += 1
                continue
            if self.ones >= 50:
                self.live = self.selected
            self.ones = 0
            if bit:
                await self._request()

    async def _request(self) -> None:
        bits = [await self._sample() for _ in range(7)]
        if all(bits):
            self.ones = 8       # the start of a line reset
            self.live = False
            return
        access, read, a2, a3, parity, stop, park = bits
        assert (stop, park) == (0, 1), "bad stop or park bit"
        assert parity == access ^ read ^ a2 ^ a3, "bad request parity"
        await self._sample()    # turnaround
        if self.waits:
            self.waits -= 1
            await self._send(self.WAIT, 3)
            self.bus.drive("target", 1, None)
            await self._sample()
            return
        register = a2 | a3 << 1
        await self._send(self.OK, 3)
        if read:
            value = self.registers[register]
            await self._send(value | (value.bit_count() & 1) << 32, 33)
            self.bus.drive("target", 1, None)
            await self._sample()
            return
        self.bus.drive("target", 1, None)
        await self._sample()    # turnaround: this edge still belongs to nobody
        value = sum([await self._sample() << i for i in range(32)])
        assert await self._sample() == value.bit_count() & 1, "bad write parity"
        self.registers[register] = value
        self.writes.append((register, value))


class Ps2Host:
    """The PC side of a PS/2 port: reads frames and sends commands."""

    def __init__(self, bus: Bus, clock: int, data: int) -> None:
        self.bus, self.clock, self.data = bus, clock, data
        self.received: list[int] = []
        self.sending = False

    async def _falling(self) -> None:
        """One falling edge, with the clock low and high times a PC accepts."""
        await self.bus.edge(self.clock, 0)

    async def run(self) -> None:
        while True:
            await self._falling()
            if self.sending:
                continue
            bits = [self.bus.level(self.data)]
            while len(bits) < 11 and not self.sending:
                start = now_us()
                await self._falling()
                if self.sending:
                    break
                assert 60 <= now_us() - start <= 100, "clock must be 10 to 16.7 kHz"
                bits.append(self.bus.level(self.data))
            if len(bits) == 11 and not self.sending:
                self._store(bits)
                await self._think()

    async def _think(self) -> None:
        """A PC keyboard controller holds the clock low while it handles each byte."""
        await self.bus.edge(self.clock, 1)
        await wait_us(5)
        self.bus.drive("pc", self.clock, 0)
        await wait_us(100)
        self.bus.drive("pc", self.clock, None)

    def _store(self, bits: list[int]) -> None:
        assert bits[0] == 0 and bits[10] == 1, "bad start or stop bit"
        assert sum(bits[1:10]) % 2 == 1, "bad parity"
        self.received.append(sum(b << i for i, b in enumerate(bits[1:9])))

    async def inhibit(self, clocks: int) -> None:
        """Hold the clock low after `clocks` falling edges, which cancels the frame."""
        for _ in range(clocks):
            await self._falling()
        await self.bus.edge(self.clock, 1)
        self.sending = True
        self.bus.drive("pc", self.clock, 0)
        await wait_us(150)
        self.sending = False
        self.bus.drive("pc", self.clock, None)

    async def command(self, value: int, good_parity: bool = True) -> None:
        self.sending = True
        self.bus.drive("pc", self.clock, 0)
        await wait_us(110)
        self.bus.drive("pc", self.data, 0)
        self.bus.drive("pc", self.clock, None)
        parity = (value.bit_count() + (1 if good_parity else 0)) & 1
        for bit in [*((value >> i) & 1 for i in range(8)), parity]:
            await self._falling()
            await wait_us(2)
            self.bus.drive("pc", self.data, None if bit else 0)
        await self._falling()
        await wait_us(2)
        self.bus.drive("pc", self.data, None)
        await self._falling()
        assert self.bus.level(self.data) == 0, "the keyboard did not acknowledge"
        await self.bus.edge(self.clock, 1)
        self.sending = False


def crc15(bits: list[int]) -> int:
    crc = 0
    for bit in bits:
        crc = (crc << 1) ^ (0x4599 if (crc >> 14 & 1) ^ bit else 0)
        crc &= 0x7FFF
    return crc


def number_bits(value: int, count: int) -> list[int]:
    return [(value >> i) & 1 for i in range(count - 1, -1, -1)]


def can_body(identifier: int, data: bytes) -> list[int]:
    """SOF to the last data bit, before stuffing."""
    head = [0, *number_bits(identifier, 11), 0, 0, 0, *number_bits(len(data), 4)]
    return head + [bit for byte in data for bit in number_bits(byte, 8)]


def stuff(bits: list[int]) -> list[int]:
    """Add the opposite bit after every five equal ones."""
    out: list[int] = []
    run = 0
    for bit in bits:
        run = run + 1 if out and out[-1] == bit else 1
        out.append(bit)
        if run == 5:
            out.append(1 - bit)
            run = 1
    return out


class CanNode:
    """Another node on the bus: receives, checks, acknowledges, and can send.

    Times are in chip clocks, 120 per bit, stretched by this node's own clock error.
    """

    def __init__(self, bus: Bus, pin: int, rate_error: float = 0.0, answer: bool = True) -> None:
        self.bus, self.pin = bus, pin
        self.bit = 120 * (1 + rate_error)
        self.answer = answer
        self.frames: list[tuple[int, bytes]] = []
        self.sending = False

    async def _until(self, clock: float) -> None:
        ahead = clock - self.bus.now()
        if ahead > 0:
            await wait_us(ahead * CLOCK_NS / 1000)

    def _last_edge(self, after: float) -> int | None:
        """The newest change of this wire later than `after`."""
        before = [(t, v >> self.pin & 1) for t, v in self.bus.trace[-12:]]
        moves = [t for (_, a), (t, b) in pairwise(before) if a != b and t > after]
        return moves[-1] if moves else None

    async def _advance(self, sample: float) -> float:
        """Wait for the next sample point, moved by any edge on the way."""
        target = sample + self.bit
        await self._until(target)
        edge = self._last_edge(sample)
        if edge is not None:
            target = edge + 0.75 * self.bit
            await self._until(target)
        return target

    async def run(self) -> None:
        while True:
            await self.bus.edge(self.pin, 0)
            if not self.sending:
                await self._receive()

    async def _receive(self) -> None:
        sample = self.bus.now() + 0.75 * self.bit
        await self._until(sample)
        bits: list[int] = []
        run, total, last = 0, 19 + 15, 1
        while len(bits) < total or run == 5:
            value = self.bus.level(self.pin)
            if run == 5:
                assert value != last, "six equal bits: stuff error"
                run = 1
            else:
                run = run + 1 if value == last else 1
                bits.append(value)
            last = value
            if len(bits) == 19:
                total = 19 + 8 * int("".join(map(str, bits[15:19])), 2) + 15
            sample = await self._advance(sample)
        await self._finish(bits, sample)

    async def _finish(self, bits: list[int], sample: float) -> None:
        """`sample` is inside the CRC delimiter. Acknowledge in the next bit."""
        text = "".join(map(str, bits))
        assert int(text[-15:], 2) == crc15(bits[:-15]), "CRC error"
        assert self.bus.level(self.pin) == 1, "bad CRC delimiter"
        data = bytes(int(text[i:i + 8], 2) for i in range(19, len(text) - 15, 8))
        self.frames.append((int(text[1:12], 2), data))
        if self.answer:
            await self._until(sample + 0.25 * self.bit)
            self.bus.drive("node", self.pin, 0)
            await self._until(sample + 1.25 * self.bit)
            self.bus.drive("node", self.pin, None)
        await self._until(sample + 9 * self.bit)

    async def send(self, bits: list[int]) -> bool:
        """Send stuffed bits. False if another node won the bus."""
        self.sending = True
        start = float(self.bus.now())
        won = True
        for bit in bits:
            self.bus.drive("node", self.pin, bit)
            await self._until(start + 0.75 * self.bit)
            if bit and not self.bus.level(self.pin):
                won = False
                break
            start += self.bit
            await self._until(start)
        self.bus.drive("node", self.pin, None)
        self.sending = False
        return won


def msb_bits(value: int, count: int) -> list[int]:
    return [value >> i & 1 for i in reversed(range(count))]


def lsb_bits(value: int, count: int) -> list[int]:
    return [value >> i & 1 for i in range(count)]


def number_of(bits: list[int]) -> int:
    """The first bit is the highest."""
    return int("".join(map(str, bits)), 2)


class FieldTag:
    """What every 125 kHz tag sees: runs of field periods and the pauses between them."""

    PERIOD_US = 8.0

    def __init__(self, bus: Bus, pin: int) -> None:
        self.bus, self.pin = bus, pin

    async def bursts(self):
        """Yield (field periods, pause in periods) for each pause."""
        await self.bus.edge(self.pin, 1)
        last, count = now_us(), 0
        while True:
            await self.bus.edge(self.pin, 1)
            length = (now_us() - last) / self.PERIOD_US
            last = now_us()
            count += 1
            if length < 1.5:
                assert abs(length - 1) < 0.01, f"field period {length * self.PERIOD_US:.3f} us"
                yield count, 0.0
                continue
            yield count, length - 1
            count = 0


class T55xxTag(FieldTag):
    """ATA5577C, fixed bit length protocol, standard write. Limits from its Table 4-5."""

    PROGRAM_PERIODS = 700

    def __init__(self, bus: Bus, pin: int) -> None:
        super().__init__(bus, pin)
        self.blocks: dict[int, int] = {}
        self.locked: set[int] = set()

    async def run(self) -> None:
        bits: list[int] | None = None
        write: tuple[int, int, int] | None = None
        async for field, pause in self.bursts():
            if pause == 0:
                if field == 65 and bits is not None:
                    write, bits = self._command(bits), None
                if field == self.PROGRAM_PERIODS and write is not None:
                    self._program(*write)
                    write = None
                continue
            assert write is None, "a gap while the tag was programming"
            if bits is None:
                assert field >= 375, "the tag was not awake yet"
                assert 8 <= pause <= 50, f"start gap {pause:.1f}"
                bits = []
                continue
            assert 8 <= pause <= 20, f"write gap {pause:.1f}"
            assert 16 <= field <= 32 or 48 <= field <= 64, f"{field} periods between gaps"
            bits.append(1 if field >= 48 else 0)

    @staticmethod
    def _command(bits: list[int]) -> tuple[int, int, int]:
        assert len(bits) == 38 and bits[:2] == [1, 0], bits
        return number_of(bits[35:]), number_of(bits[3:35]), bits[2]

    def _program(self, address: int, data: int, lock: int) -> None:
        assert address not in self.locked, f"block {address} is locked"
        self.blocks[address] = data
        if lock:
            self.locked.add(address)


def t55xx_write(address: int, data: int, lock: int = 0) -> list[int]:
    """Opcode 10 (page 0), lock bit, data, block address."""
    return [1, 0, lock] + msb_bits(data, 32) + msb_bits(address, 3)


class Em4305Tag(FieldTag):
    """EM4305, Write Word. The tag modulates for 16 periods after a wait of 16.

    A pause before the end of those 32 periods is a 0, and the tag starts over when the
    field returns. No pause is a 1.
    """

    PROGRAM_PERIODS = 1353      # power check 1.48 ms and EEPROM write 9.34 ms

    def __init__(self, bus: Bus, pin: int) -> None:
        super().__init__(bus, pin)
        self.words: dict[int, int] = {}

    async def run(self) -> None:
        bits: list[int] | None = None
        write: tuple[int, int] | None = None
        async for field, pause in self.bursts():
            if pause == 0:
                if write is None and bits is not None and len(bits) == 57:
                    write, bits = self._command(bits), None
                if write is not None and field == self.PROGRAM_PERIODS:
                    self.words[write[0]] = write[1]
                    write = None
                continue
            assert write is None, "a field stop while the tag was programming"
            if bits is None:
                assert pause >= 18, f"first field stop {pause:.1f}"
                bits = []
                continue
            assert 14 <= pause <= 23.5, f"field stop {pause:.1f}"
            ones, rest = divmod(field, 32)
            assert 16 <= rest < 32, f"field stop {rest} periods into a bit"
            bits += [1] * ones + [0]

    @staticmethod
    def _command(bits: list[int]) -> tuple[int, int]:
        assert bits[:5] == [0, 0, 1, 0, 1], f"not a Write Word: {bits[:5]}"
        address, rows, columns = bits[5:12], bits[12:48], bits[48:57]
        assert sum(address) % 2 == 0 and address[4:6] == [0, 0], address
        data: list[int] = []
        for start in range(0, 36, 9):
            row = rows[start:start + 9]
            assert sum(row) % 2 == 0, f"row parity {row}"
            data += row[:8]
        want = [sum(data[i::8]) % 2 for i in range(8)] + [0]
        assert columns == want, f"column parity {columns}, not {want}"
        return number_of(address[3::-1]), number_of(data[::-1])


def em4305_write(address: int, data: int) -> list[int]:
    """A 0, the Write Word code, the address, and the data, with every parity bit."""
    where = lsb_bits(address, 4) + [0, 0]
    rows = [lsb_bits(data >> shift & 0xFF, 8) for shift in (0, 8, 16, 24)]
    body = [bit for row in rows for bit in [*row, sum(row) % 2]]
    columns = [sum(column) % 2 for column in zip(*rows)]
    return [0, 0, 1, 0, 1, *where, sum(where) % 2, *body, *columns, 0]


class MdioPhy:
    """An Ethernet PHY: clause 22 registers at one address, and clause 45 at one port."""

    def __init__(self, bus: Bus, mdc: int, mdio: int, address: int, registers: dict[int, int]) -> None:
        self.bus, self.mdc, self.mdio = bus, mdc, mdio
        self.address = address
        self.registers = registers
        self.extended: dict[tuple[int, int], int] = {}
        self.pointer = 0
        self.last_rise = 0.0

    async def _bit(self) -> int:
        """Sample on the rising clock edge. The data must be 10 ns early."""
        before = now_us()
        level = self.bus.level(self.mdio)
        clock_was_low = not self.bus.level(self.mdc)
        while True:
            await self.bus.changed.wait()
            if self.bus.level(self.mdio) != level:
                level, before = self.bus.level(self.mdio), now_us()
            if self.bus.level(self.mdc) and clock_was_low:
                break
            clock_was_low = not self.bus.level(self.mdc)
        assert now_us() - self.last_rise >= 0.399, f"MDC period {now_us() - self.last_rise:.3f} us"
        assert now_us() - before >= 0.010, "MDIO moved too close to the clock edge"
        self.last_rise = now_us()
        return level

    async def _drive(self, bit: int | None) -> None:
        """300 ns after the last rising edge, the slowest a PHY may be."""
        await wait_us(self.last_rise + 0.300 - now_us())
        self.bus.drive("phy", self.mdio, bit)

    async def _take(self, count: int) -> int:
        return number_of([await self._bit() for _ in range(count)])

    async def run(self) -> None:
        while True:
            ones = 0
            while await self._bit():
                ones += 1
            assert ones >= 32, f"a preamble of {ones} bits"
            await self._frame()

    async def _frame(self) -> None:
        clause22 = await self._bit()
        code, port, where = await self._take(2), await self._take(5), await self._take(5)
        if clause22:
            await self._clause22(code, port, where)
        else:
            await self._clause45(code, port, where)

    async def _clause22(self, code: int, port: int, where: int) -> None:
        assert code in (1, 2), f"operation {code}"
        if code == 2:
            await self._answer(self.registers[where] if port == self.address else None)
            return
        value = await self._written()
        if port == self.address:
            self.registers[where] = value

    async def _clause45(self, code: int, port: int, device: int) -> None:
        mine = port == self.address
        if code >= 2:
            await self._answer(self.extended[(device, self.pointer)] if mine else None)
            return
        value = await self._written()
        if not mine:
            return
        if code == 0:
            self.pointer = value
        else:
            self.extended[(device, self.pointer)] = value

    async def _written(self) -> int:
        assert await self._take(2) == 2, "turnaround of a write must be 10"
        return await self._take(16)

    async def _answer(self, value: int | None) -> None:
        await self._bit()
        for bit in [0, *msb_bits(value, 16)] if value is not None else [None] * 17:
            await self._drive(bit)
            await self._bit()
        await self._drive(None)


class TftPanel:
    """ST7735, 128 x 160 pixels, 16 bits each. Serial timing from its datasheet."""

    CLOCK_US, HALF_US, SETUP_US = 0.066, 0.015, 0.010

    def __init__(self, bus: Bus) -> None:
        self.bus = bus
        self.pixels: dict[tuple[int, int], int] = {}
        self.columns, self.rows = (0, 127), (0, 159)
        self.command = 0
        self.arguments: list[int] = []
        self.commands: list[int] = []
        self.registers: dict[int, list[int]] = {}

    async def run(self) -> None:
        """P0 = CS_N, P1 = SCK, P2 = MOSI, P3 = D/C."""
        bits: list[int] = []
        rise = fall = moved = 0.0
        before = self.bus.levels
        while True:
            await self.bus.changed.wait()
            now, after = now_us(), self.bus.levels
            changed, before = before ^ after, after
            if changed & 0b0100:
                moved = now
            if changed & 1:
                assert not bits, "chip select moved inside a byte"
            if after & 1 or not changed & 2:
                continue
            if not after & 2:
                assert now - rise >= self.HALF_US, "SCK high is too short"
                fall = now
                continue
            assert now - rise >= self.CLOCK_US and now - fall >= self.HALF_US, "SCK is too fast"
            assert now - moved >= self.SETUP_US, "MOSI moved too close to the clock edge"
            rise = now
            bits.append(after >> 2 & 1)
            if len(bits) == 8:
                self._byte(number_of(bits), after >> 3 & 1)
                bits = []

    def _byte(self, value: int, is_data: int) -> None:
        if not is_data:
            self.command, self.arguments = value, []
            self.commands.append(value)
            return
        self.arguments.append(value)
        self.registers[self.command] = self.arguments
        if self.command == 0x2C and len(self.arguments) % 2 == 0:
            self._pixel(len(self.arguments) // 2 - 1, self.arguments[-2] << 8 | value)
        elif self.command in (0x2A, 0x2B) and len(self.arguments) == 4:
            first, last = (int.from_bytes(self.arguments[i:i + 2], "big") for i in (0, 2))
            assert first <= last, (first, last)
            if self.command == 0x2A:
                self.columns = (first, last)
            else:
                self.rows = (first, last)

    def _pixel(self, index: int, color: int) -> None:
        width = self.columns[1] - self.columns[0] + 1
        height = self.rows[1] - self.rows[0] + 1
        row, column = divmod(index % (width * height), width)
        self.pixels[(self.columns[0] + column, self.rows[0] + row)] = color


class PdReceiver:
    """USB Power Delivery receiver: biphase mark, 4b5b, SOP, CRC-32, and line release."""

    BIT_US = 1 / 0.3
    SYMBOLS = (
        0b11110, 0b01001, 0b10100, 0b10101, 0b01010, 0b01011, 0b01110, 0b01111,
        0b10010, 0b10011, 0b10110, 0b10111, 0b11010, 0b11011, 0b11100, 0b11101,
    )
    SYNC_1, SYNC_2, END = 0b11000, 0b10001, 0b01101

    def __init__(self, bus: Bus, pin: int) -> None:
        self.bus, self.pin = bus, pin
        self.messages: list[bytes] = []

    async def run(self) -> None:
        while True:
            await self.bus.edge(self.pin, 1)
            self._packet(self._bits(await self._intervals()))

    async def _intervals(self) -> list[float]:
        """Time between edges, until the line rests low for two bits."""
        found: list[float] = []
        while True:
            start = now_us()
            try:
                await with_timeout(self.bus.changed.wait(), round(2 * self.BIT_US * 1000), "ns")
            except SimTimeoutError:
                assert self.bus.level(self.pin) == 0, "the line must end low"
                return found
            found.append(now_us() - start)

    def _bits(self, intervals: list[float]) -> list[int]:
        """One long interval is a 0, two short ones are a 1. 300 kbit/s within 10 %."""
        bits: list[int] = []
        half = False
        for length in intervals:
            short = length < 0.75 * self.BIT_US
            want = self.BIT_US / 2 if short else self.BIT_US
            assert abs(length - want) < 0.1 * want, f"interval {length:.3f} us"
            assert short or not half, "half a 1"
            if not short:
                bits.append(0)
            elif half:
                bits.append(1)
            half = short and not half
        return bits

    def _packet(self, bits: list[int]) -> None:
        assert bits[:64] == [0, 1] * 32, "preamble"
        symbols = [sum(b << i for i, b in enumerate(bits[n:n + 5])) for n in range(64, len(bits) - 4, 5)]
        assert symbols[:4] == [self.SYNC_1] * 3 + [self.SYNC_2], symbols[:4]
        end = symbols.index(self.END)
        nibbles = [self.SYMBOLS.index(code) for code in symbols[4:end]]
        data = bytes(low | high << 4 for low, high in zip(nibbles[::2], nibbles[1::2]))
        body, check = data[:-4], int.from_bytes(data[-4:], "little")
        assert check == zlib.crc32(body), f"CRC {check:08x}"
        assert len(body) == 2 + 4 * (body[1] >> 4 & 7), "length does not match the header"
        self.messages.append(body)
