# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""The frame guard's order format, a sender, and the exchange that reads what gets through."""

from __future__ import annotations

from dataclasses import dataclass

from cocotb.triggers import Timer

from library.bus import CLOCK_NS, Bus

BIT = 6
PREAMBLE, SFD, ORDER_TYPE = 0xAA, 0xD5, 0x4F


@dataclass(frozen=True)
class Order:
    ident: int
    quantity: int
    price: int
    kind: int = ORDER_TYPE

    def body(self) -> bytes:
        return bytes([self.kind, self.ident, self.quantity]) + self.price.to_bytes(2, "little")


# The order as it goes down the wire, in bits.
FIELDS = (("Preamble", 8), ("Start", 8), ("Type", 8), ("Id", 8), ("Quantity", 8), ("Price", 16), ("CRC", 8), ("End", 2))
# Two orders for the website: at the price limit, and one above it.
RECORDED_ORDERS = (("passed", Order(7, 100, 10500)), ("blocked", Order(8, 100, 10501)))


def crc8(data: bytes) -> int:
    """Poly 0x31 reflected, init 0xFF."""
    crc = 0xFF
    for byte in data:
        crc ^= byte
        for _ in range(8):
            crc = crc >> 1 ^ (0x8C if crc & 1 else 0)
    return crc


def order_bits(order: Order, crc_error: int = 0, sfd: int = SFD) -> list[int]:
    body = order.body()
    data = bytes([PREAMBLE, sfd]) + body + bytes([crc8(body) ^ crc_error])
    return [byte >> i & 1 for byte in data for i in range(8)] + [1, 0]


async def clocks(count: float) -> None:
    await Timer(round(count * CLOCK_NS * 1000), "ps")


async def send(bus: Bus, pin: int, bits: list[int], gap_bits: int, bit_clocks: float = BIT) -> None:
    """Drive the bits, then leave the line idle."""
    for bit in [*bits, *[1] * gap_bits]:
        bus.drive("sender", pin, bit)
        await clocks(bit_clocks)


class Exchange:
    """Accepts an order only with the right SFD, CRC, and end mark."""

    def __init__(self, bus: Bus, pin: int) -> None:
        self.bus, self.pin = bus, pin
        self.accepted: list[bytes] = []
        self.cut_short = 0

    async def run(self) -> None:
        while True:
            await self.bus.edge(self.pin, 0)
            await clocks(BIT / 2)
            bits = await self._bits(66)
            data = bytes(sum(bits[8 * i + k] << k for k in range(8)) for i in range(8))
            whole = data[:2] == bytes([PREAMBLE, SFD]) and bits[64:] == [1, 0]
            if whole and crc8(data[2:7]) == data[7]:
                self.accepted.append(data[2:7])
            else:
                self.cut_short += 1
                await self._idle(bits)

    async def _bits(self, count: int) -> list[int]:
        bits = []
        for _ in range(count):
            bits.append(self.bus.level(self.pin))
            await clocks(BIT)
        return bits

    async def _idle(self, bits: list[int]) -> None:
        """Wait until the line has been high for 4 bits, counting the ones already seen."""
        recent = bits[-4:]
        while 0 in recent:
            recent = [*recent[1:], self.bus.level(self.pin)]
            await clocks(BIT)
