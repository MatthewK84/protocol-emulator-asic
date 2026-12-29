# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""Frame guard: an order leaves lane 0 while lane 1 checks it, and a bad one never counts."""

from __future__ import annotations

import json
import random
from itertools import pairwise
from pathlib import Path

import cocotb
from cocotb.triggers import ClockCycles
from library.bus import CLOCK_NS, Bus
from library.orders import RECORDED_ORDERS, Exchange, Order, order_bits, send
from test_buffers import RX, RX_LANE1, RX_ON, burst_read, configure, level

from test import GATES, ROOT, Host, pulse_reset, reset_dut_hardened

IMAGE = ROOT / "programs" / "frame_guard.hex"
PASSED, BAD_TYPE, BAD_QUANTITY, BAD_PRICE, BAD_CRC = range(5)
MAX_QUANTITY, MIN_PRICE, MAX_PRICE = 100, 9500, 10500
GUARD_CRC = (0x8C, 0xFF, 0, 0x40 | 8)
# The instructions of a limit: MOV Y, ISR, then AND or OR on ACC, and on OSR for the lower one.
MOVE, AND_ACC, OR_ACC, AND_OSR, OR_OSR = 0x4280, 0x4A00, 0x4B00, 0x4A60, 0x4B60
OUTPUT, SOURCE, LANE1_PIN = 0, 1, 4


def limit_places(words: list[int]) -> tuple[list[int], list[int], list[int]]:
    """Addresses of the quantity, upper price, and lower price instructions."""
    after = [i + 1 for i, word in enumerate(words) if word == MOVE]
    return after[:8], after[8:], [i + 1 for i in after[8:]]


def join(levels: int) -> int:
    """The outside wire from the input to lane 1's own pin."""
    return levels & ~0x10 | (levels >> SOURCE & 1) << 4


class Guard:
    def __init__(self, dut, host: Host, joined: bool) -> None:
        self.dut, self.host = dut, host
        self.bus = Bus(dut, route=join if joined else None)
        self.exchange = Exchange(self.bus, OUTPUT)
        self.sent = 0

    async def play(self, bits: list[int], gap_bits: int = 60) -> None:
        await send(self.bus, SOURCE, bits, gap_bits)

    async def reports(self) -> bytes:
        self.host.gap = 4
        count, overflow = await level(self.host, RX)
        assert not overflow
        return await burst_read(self.host, 1, count)


def patched(words: list[int], quantity: int, low: int, high: int) -> list[int]:
    """The image with other limits: one AND or OR per bit."""
    places = limit_places(words)
    out = list(words)
    pairs = ((AND_ACC, OR_ACC), (AND_ACC, OR_ACC), (AND_OSR, OR_OSR))
    for where, limit, choices in zip(places, (quantity, high, low), pairs):
        for bit, addr in enumerate(where):
            assert words[addr] in choices
            out[addr] = choices[0] if limit >> bit & 1 else choices[1]
    return out


async def guard(dut, mask: int = 3, limits: tuple[int, int, int] | None = None,
                joined: bool = True) -> Guard:
    await reset_dut_hardened(dut)
    await pulse_reset(dut)
    host = Host(dut, gap=1)
    words = [int(token, 16) for token in IMAGE.read_text(encoding="utf-8").split()]
    if limits is not None:
        words = patched(words, *limits)
    for addr, word in enumerate(words):
        await host.write_imem_word(addr, word)
    host.gap = 4
    for field, word in enumerate(GUARD_CRC):
        await host.write_crc(1, field, word)
    await configure(host, RX_ON | RX_LANE1)
    g = Guard(dut, host, joined)
    g.bus.drive("sender", SOURCE, 1)
    await host.eng_reset()
    await host.start(mask)
    await host.set_bit(3, 1)
    await ClockCycles(dut.clk, 40)
    g.bus.restart()
    cocotb.start_soon(g.exchange.run())
    return g


LIMITS = (MAX_QUANTITY, MIN_PRICE, MAX_PRICE)


def verdict(order: Order, limits: tuple[int, int, int]) -> int:
    quantity, low, high = limits
    if order.kind != 0x4F:
        return BAD_TYPE
    if order.quantity > quantity:
        return BAD_QUANTITY
    return PASSED if low <= order.price <= high else BAD_PRICE


async def check_orders(g: Guard, orders: list[Order], limits: tuple[int, int, int], gap: int) -> None:
    """Send orders and compare what got through, and what was reported, with the rules."""
    for order in orders:
        await g.play(order_bits(order), gap)
    await ClockCycles(g.dut.clk, 600)
    want = [verdict(order, limits) for order in orders]
    assert g.exchange.accepted == [o.body() for o, v in zip(orders, want) if v == PASSED]
    known = [(v, 0 if v == BAD_TYPE else o.ident) for o, v in zip(orders, want)]
    assert await g.reports() == b"".join(map(bytes, known))


@cocotb.test()
async def test_limits(dut) -> None:
    """Both sides of every limit, with the shortest gap between orders that works."""
    g = await guard(dut)
    cases = [
        (100, 10000), (101, 10000), (0, 10000), (255, 10000), (228, 10000),
        (50, 9499), (50, 9500), (50, 10500), (50, 10501), (50, 0), (50, 65535), (50, 10756),
    ]
    orders = [Order(i, q, p) for i, (q, p) in enumerate(cases)]
    orders += [Order(0x80, 50, 10000, kind=0x4E), Order(0x81, 50, 10000)]
    await check_orders(g, orders, LIMITS, gap=3)


@cocotb.test()
async def test_delay_is_constant(dut) -> None:
    """Every edge of a good order leaves the same number of clocks after it arrives."""
    g = await guard(dut)
    delays: set[int] = set()
    for i in range(4 if GATES else 24):
        await ClockCycles(dut.clk, 7 * i % 11 + 1)
        start = len(g.bus.trace)
        await g.play(order_bits(Order(i * 37 & 0xFF, i * 4, 9500 + i * 41)), 20)
        moves = pin_moves(g.bus.trace[start - 1:])
        arrive, leave = moves[SOURCE], moves[OUTPUT]
        assert len(arrive) == len(leave) and len(arrive) > 10
        delays |= {b - a for a, b in zip(arrive, leave)}
    assert len(delays) == 1, delays
    clocks = delays.pop()
    record = {"pin_to_pin_clocks": clocks, "pin_to_pin_ns": round(clocks * CLOCK_NS, 1)}
    dut._log.info("frame guard %s", record)
    if not GATES:
        path = Path("output/frame_guard.json")
        path.parent.mkdir(exist_ok=True)
        path.write_text(json.dumps(record) + "\n", encoding="utf-8")


@cocotb.test(skip=GATES)
async def test_recorded_orders(dut) -> None:
    """The two recordings that the website plays."""
    for name, order in RECORDED_ORDERS:
        g = await guard(dut)
        await ClockCycles(dut.clk, 24)
        await g.play(order_bits(order), 30)
        assert g.exchange.accepted == ([order.body()] if name == "passed" else [])
        g.bus.save(Path(f"output/traces/frame_guard.{name}.bin"), 1)


def pin_moves(trace: list[tuple[int, int]]) -> dict[int, list[int]]:
    """Times at which the input and the output change."""
    found: dict[int, list[int]] = {SOURCE: [], OUTPUT: []}
    for (_, before), (when, after) in pairwise(trace):
        for pin, times in found.items():
            if (before ^ after) >> pin & 1:
                times.append(when)
    return found


@cocotb.test()
async def test_damaged_orders(dut) -> None:
    """Wrong CRC, wrong SFD, noise, and a truncated order. The next good one still passes."""
    g = await guard(dut)
    good = Order(9, 10, 10000)
    for bits in (order_bits(good, crc_error=0x10), order_bits(good, sfd=0xD4), [0], order_bits(good)[:37]):
        await g.play(bits, 120)
        await g.play(order_bits(good), 60)
    assert g.exchange.accepted == [good.body()] * 4
    reports = await g.reports()
    assert reports.count(bytes([PASSED, 9])) >= 4 and bytes([BAD_CRC, 9]) in reports


@cocotb.test()
@cocotb.parametrize(skew=[-1, 1], rate_error=[-0.001, 0.001])
async def test_uneven_wires(dut, skew: int, rate_error: float) -> None:
    """The lanes see an edge one clock apart, and the sender's clock is 0.1 % off."""
    g = await guard(dut, joined=False)
    g.bus.drive("sender", LANE1_PIN, 1)
    orders = [Order(1, 100, 9500), Order(2, 101, 10000), Order(3, 1, 10500), Order(4, 1, 10501)]
    pins = (SOURCE, LANE1_PIN) if skew > 0 else (LANE1_PIN, SOURCE)
    for order in orders:
        bits = order_bits(order)
        first = cocotb.start_soon(send(g.bus, pins[0], bits, 8, 6 * (1 + rate_error)))
        await ClockCycles(dut.clk, 1)
        await send(g.bus, pins[1], bits, 8, 6 * (1 + rate_error))
        await first
    assert g.exchange.accepted == [orders[0].body(), orders[2].body()]


@cocotb.test()
async def test_dead_guard_blocks(dut) -> None:
    """With lane 1 stopped, nothing gets through."""
    g = await guard(dut, mask=1)
    for i in range(3):
        await g.play(order_bits(Order(i, 10, 10000)), 60)
    assert g.exchange.accepted == [] and g.exchange.cut_short == 3


@cocotb.test(skip=GATES)
@cocotb.parametrize(seed=[1, 2, 3])
async def test_random_limits(dut, seed: int) -> None:
    """New limits, written as instructions, and orders on and around them."""
    rng = random.Random(seed)
    low, high = sorted(rng.sample(range(1, 65535), 2))
    limits = (rng.randrange(256), low, high)
    g = await guard(dut, limits=limits)
    near = [low - 1, low, high, high + 1]
    orders = [
        Order(rng.randrange(256), rng.choice([limits[0], min(255, limits[0] + 1), rng.randrange(256)]),
              rng.choice([*near, rng.randrange(65536)]), rng.choice([0x4F] * 9 + [0x5F]))
        for _ in range(80)
    ]
    await check_orders(g, orders, limits, gap=rng.randrange(3, 9))
