# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""The device at the other end of each wire, written from its protocol and not from ours.

Every model keeps real time in microseconds and raises on a timing it would not accept.
"""

from __future__ import annotations

from itertools import pairwise

from cocotb.triggers import Timer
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
