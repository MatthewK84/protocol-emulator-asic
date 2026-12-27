# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""Packet buffers, burst commands, and one program per lane, seen from the pins only."""

from __future__ import annotations

import random
import zlib

import cocotb
from cocotb.triggers import ClockCycles
from pins import Wire, reflected_crc

from test import Host, load_hex, pulse_reset, reset_dut_hardened

H_TX_PUSH, H_RD_FAULT = 0x06, 0x0E
H_TX_BURST, H_RX_BURST, H_BUF_CFG, H_RD_LEVEL = 0x0F, 0x10, 0x11, 0x12
H_WR_IMEM_LANE, H_RD_IMEM_LANE = 0x13, 0x14
TX_ON, TX_LANE1, RX_ON, RX_LANE1 = 1, 2, 4, 8
TX, RX = 0, 1
CAPACITY = 1537  # three macros and the output register
SCK_FLOOR = 4

JMP, JTX, PULL, MOV_ISR_OSR, PUSH = 0x5000, 0x5700, 0x6400, 0x4460, 0x6000


async def fast_byte(host: Host, mosi: int) -> int:
    """One byte at the SPI limit: 8 clocks per bit, data changing with the falling edge."""
    miso = 0
    for shift in range(7, -1, -1):
        host.ui = (host.ui & ~0b101) | (((mosi >> shift) & 1) << 2)
        host._drive()
        await host.settle(SCK_FLOOR)
        await host.set_bit(0, 1)
        await host.settle(SCK_FLOOR)
        miso = (miso << 1) | (int(host.dut.uo_out.value) & 1)
    return miso


async def burst(host: Host, header: list[int], data: bytes) -> bytes:
    await host.begin()
    got = [await fast_byte(host, byte) for byte in [*header, *data]]
    await host.settle(SCK_FLOOR)
    await host.end()
    return bytes(got[len(header):])


async def burst_write(host: Host, lane: int, data: bytes) -> None:
    await burst(host, [H_TX_BURST, lane], data)


async def burst_read(host: Host, lane: int, count: int) -> bytes:
    return await burst(host, [H_RX_BURST, lane], bytes(count))


async def level(host: Host, which: int) -> tuple[int, bool]:
    """Bytes waiting in a buffer, and whether the RX side has ever filled up."""
    high, low = await host.cmd(H_RD_LEVEL, [which], read_n=2)
    return ((high & 7) << 8) | low, high & 0x80 != 0


async def configure(host: Host, ctrl: int, start_bytes: int = 0) -> None:
    assert start_bytes % 8 == 0
    await host.cmd(H_BUF_CFG, [ctrl, start_bytes // 8])


async def load_lane(host: Host, lane: int, words: list[int]) -> None:
    for addr, word in enumerate(words):
        await host.cmd(H_WR_IMEM_LANE, [lane, addr, word >> 8, word & 0xFF])


async def host_fault(host: Host) -> bool:
    return (await host.cmd(H_RD_FAULT, read_n=1))[0] & 2 != 0


async def fresh(dut) -> Host:
    await pulse_reset(dut)
    return Host(dut, gap=SCK_FLOOR)


async def echo_on(host: Host, lane: int) -> None:
    """The lane sends every byte back. It looks before it pulls, as a pull times out."""
    base = 128 * lane
    program = [JTX | (base + 2), JMP | base, PULL, MOV_ISR_OSR, PUSH, JMP | base]
    for addr, word in enumerate(program, start=base):
        await host.cmd(H_WR_IMEM_LANE, [lane, addr, word >> 8, word & 0xFF])
    await host.eng_reset()
    await host.start(1 << lane)
    await host.run()


@cocotb.test()
async def test_each_lane_has_its_own_program(dut):
    await reset_dut_hardened(dut)
    host = await fresh(dut)
    for addr in (0, 1, 128, 255):
        await host.cmd(H_WR_IMEM_LANE, [0, addr, 0xA0, addr])
        await host.cmd(H_WR_IMEM_LANE, [1, addr, 0x5F, addr ^ 0xFF])
    for addr in (0, 1, 128, 255):
        for lane, want in ((0, 0xA000 | addr), (1, 0x5F00 | (addr ^ 0xFF))):
            got = await host.cmd(H_RD_IMEM_LANE, [lane, addr], read_n=2)
            assert (got[0] << 8) | got[1] == want, (lane, addr, got)
    await host.write_imem_word(1, 0x1234)  # the old command still writes both
    for lane in (0, 1):
        assert await host.cmd(H_RD_IMEM_LANE, [lane, 1], read_n=2) == [0x12, 0x34]
    assert not await host_fault(host)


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
async def test_a_burst_works_without_a_buffer(dut):
    await reset_dut_hardened(dut)
    host = await fresh(dut)
    await echo_on(host, 1)
    await burst_write(host, 1, b"abcd")
    assert await burst_read(host, 1, 4) == b"abcd"
    assert not await host_fault(host)


@cocotb.test()
async def test_the_start_level_holds_bytes_back(dut):
    await reset_dut_hardened(dut)
    host = await fresh(dut)
    await configure(host, TX_ON | RX_ON, start_bytes=64)
    await echo_on(host, 0)
    await host.begin()
    for byte in (H_TX_BURST, 0, *range(63)):
        await host.xfer_byte(byte)
    await ClockCycles(dut.clk, 100)
    assert int(dut.uo_out.value) & 0x10 == 0, "64 bytes are needed"
    await host.xfer_byte(63)
    await ClockCycles(dut.clk, 40)
    assert int(dut.uo_out.value) & 0x10 != 0
    await host.end()
    assert await burst_read(host, 0, 64) == bytes(range(64))
    # A frame shorter than the level goes when its burst ends.
    for data in (b"x", b"short"):
        await burst_write(host, 0, data)
        assert await burst_read(host, 0, len(data)) == data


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


@cocotb.test()
async def test_bad_arguments_fault_without_effect(dut):
    await reset_dut_hardened(dut)
    for opcode, payload in (
        (H_TX_BURST, [2, 0x55]),
        (H_RX_BURST, [2, 0, 0]),
        (H_BUF_CFG, [0x10, 0]),
        (H_RD_LEVEL, [2]),
        (H_WR_IMEM_LANE, [2, 0, 1, 2]),
        (H_RD_IMEM_LANE, [2, 0]),
    ):
        host = await fresh(dut)
        await host.cmd(H_WR_IMEM_LANE, [0, 0, 0xBE, 0xEF])
        assert not await host_fault(host)
        await host.cmd(opcode, payload)
        assert await host_fault(host), hex(opcode)
        assert await host.read_imem(0) == 0xBEEF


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
    for size in (60, 1514):
        data = random.Random(size).randbytes(size)
        head = [size & 0xFF, (size + 255) // 256]
        await burst_write(host, 0, bytes(head) + data)
        await ClockCycles(dut.clk, 48 * 80)
        frame = data + zlib.crc32(data).to_bytes(4, "little")
        total = len(frame) + 3
        assert await level(host, RX) == (total, False), size
        got = await burst_read(host, 1, total)
        reversed_bits = bytes(int(f"{byte:08b}"[::-1], 2) for byte in got[:-3])
        assert reversed_bits == frame, size
        assert got[-3:] == bytes([0]) + len(frame).to_bytes(2, "little")
    on = sum((pins >> 1) & 1 for pins in wire.pins)
    assert on == sum(48 * (size + 12) + 18 for size in (60, 1514)), "exactly 6 clocks a bit"
    task.cancel()
    assert not await host_fault(host)
