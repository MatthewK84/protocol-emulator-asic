# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""Packet buffers, burst commands, and one program per lane, seen from the pins only."""

from __future__ import annotations

import random

import cocotb
from cocotb.triggers import ClockCycles

from test import Host, pulse_reset, reset_dut_hardened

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


@cocotb.test()
async def test_a_burst_reaches_all_three_memories(dut):
    """Short enough for the gate-level run, where it checks the wiring of every macro."""
    await reset_dut_hardened(dut)
    host = await fresh(dut)
    await configure(host, TX_ON | RX_ON)
    await echo_on(host, 0)
    data = random.Random(9).randbytes(1040)
    await burst_write(host, 0, data)
    await ClockCycles(dut.clk, 200)
    assert await burst_read(host, 0, len(data)) == data
    assert not await host_fault(host)
