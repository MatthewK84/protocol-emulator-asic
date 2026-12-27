# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""Packet buffer tests that take about a million clocks: too long at gate level."""

from __future__ import annotations

import random
import zlib

import cocotb
from cocotb.triggers import ClockCycles
from pins import Wire, reflected_crc
from test_buffers import (
    CAPACITY,
    RX,
    RX_LANE1,
    RX_ON,
    SCK_FLOOR,
    TX,
    TX_LANE1,
    TX_ON,
    burst_read,
    burst_write,
    configure,
    echo_on,
    fresh,
    host_fault,
    level,
    load_lane,
)

from test import load_hex, reset_dut_hardened


@cocotb.test()
async def test_a_full_buffer_echoes_in_order(dut):
    """Every bank, both byte halves, and the pointer wrap, on both lanes."""
    await reset_dut_hardened(dut)
    rng = random.Random(7)
    for lane, ctrl in ((0, TX_ON | RX_ON), (1, TX_ON | TX_LANE1 | RX_ON | RX_LANE1)):
        host = await fresh(dut)
        await configure(host, ctrl)
        await echo_on(host, lane)
        for size in (900, 1100):
            data = rng.randbytes(size)
            await burst_write(host, lane, data)
            await ClockCycles(dut.clk, 200)
            assert await level(host, RX) == (size, False)
            first = await burst_read(host, lane, 5)  # a short burst loses nothing
            one = await host.rx_pop(lane)
            rest = await burst_read(host, lane, size - 6)
            assert first + bytes([one]) + rest == data, (lane, size)
            assert await level(host, RX) == (0, False)
        assert await burst_read(host, lane, 2) == b"\0\0"
        assert not await host_fault(host)

@cocotb.test()
async def test_full_buffers_are_reported(dut):
    await reset_dut_hardened(dut)
    host = await fresh(dut)
    await configure(host, TX_ON | RX_ON)
    # The lane is halted, so its FIFO takes 4 bytes and the buffer keeps the rest.
    data = random.Random(8).randbytes(CAPACITY + 4)
    await burst_write(host, 0, data)
    assert await level(host, TX) == (CAPACITY, False)
    assert not await host_fault(host)
    await host.tx_push(0, 0xEE)
    assert await host_fault(host), "a byte too many must not vanish quietly"
    # Now move everything across. The RX side has room for the same amount.
    await echo_on(host, 0)
    await ClockCycles(dut.clk, 20_000)
    assert await level(host, TX) == (0, False)
    assert await level(host, RX) == (CAPACITY, True)
    assert await burst_read(host, 0, len(data)) == data
    await configure(host, RX_ON)
    assert await level(host, RX) == (0, False)


def ethernet_route(pins: int) -> int:
    """Lane 0 sends on P0 and reads P2 back; lane 1 receives on P0."""
    return (pins & 4) | ((pins & 1) << 4)


@cocotb.test()
async def test_the_longest_ethernet_frame_crosses_at_ten_megabits(dut):
    """Two programs at once, the host at its SPI limit, 6 clocks per bit on the wire."""
    await reset_dut_hardened(dut)
    host = await fresh(dut)
    host.gap = 1  # loading works at one clock per phase
    await load_lane(host, 0, load_hex("eth_tx_10m.hex"))
    receiver = load_hex("eth_rx_10m.hex")
    assert receiver[128] == 0
    receiver[128] = 0x5000  # lane 1 starts at 128: jump to the program
    await load_lane(host, 1, receiver)
    await reflected_crc(host, 32, 0xEDB8_8320, 0xDEBB_20E3)
    host.gap = SCK_FLOOR
    await configure(host, TX_ON | RX_ON | RX_LANE1, start_bytes=384)
    await host.eng_reset()
    await host.start(3)
    wire = Wire(dut, ethernet_route)
    task = cocotb.start_soon(wire.run())
    await host.run()
    await ClockCycles(dut.clk, 300)
    for size in (1, 253, 1514):
        data = random.Random(size).randbytes(size)
        head = [size & 0xFF, (size + 255) // 256]
        await burst_write(host, 0, bytes(head) + data)
        # Below the start level a frame waits for the end of its burst.
        left = size if size < 384 else 0
        await ClockCycles(dut.clk, 48 * (left + 80))
        frame = data + zlib.crc32(data).to_bytes(4, "little")
        total = len(frame) + 3
        assert await level(host, RX) == (total, False), size
        got = await burst_read(host, 1, total)
        reversed_bits = bytes(int(f"{byte:08b}"[::-1], 2) for byte in got[:-3])
        assert reversed_bits == frame, size
        assert got[-3:] == bytes([0]) + len(frame).to_bytes(2, "little")
    on = sum((pins >> 1) & 1 for pins in wire.pins)
    assert on == sum(48 * (size + 12) + 18 for size in (1, 253, 1514)), "exactly 6 clocks a bit"
    task.cancel()
    assert not await host_fault(host)
