# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
#
# Pin-level regressions for silicon bugs. GLS-safe: top-level pins only.
# Each program in test/regressions/ failed before its fix.

import cocotb
from cocotb.triggers import ClockCycles, RisingEdge

from test import ROOT, Host, reset_dut_hardened

REGRESSIONS = ROOT / "test" / "regressions"
STEP = 4
EXT_TRIG = 5


async def boot_regression(dut, name: str, tx: tuple[int, ...] = ()) -> Host:
    """Load only the words the program uses, then arm lane 0 with RUN low."""
    await reset_dut_hardened(dut)
    host = Host(dut)
    words = [int(tok, 16) for tok in (REGRESSIONS / f"{name}.hex").read_text().split()]
    used = max(i for i, word in enumerate(words) if word) + 1
    await host.write_imem(words[:used])
    await host.eng_reset()
    for byte in tx:
        await host.tx_push(0, byte)
    await host.start(0x01)
    return host


def pin(dut, index: int) -> int:
    return (int(dut.uio_out.value) >> index) & 1


def halted(dut) -> bool:
    return bool(int(dut.uo_out.value) & 0x04)


async def run_until_halt(dut, limit: int = 2000) -> None:
    for _ in range(limit):
        await RisingEdge(dut.clk)
        if halted(dut):
            return
    raise AssertionError("program did not halt")


@cocotb.test()
async def test_fifo_back_to_back(dut):
    host = await boot_regression(dut, "fifo_back_to_back", (0x11, 0x22))
    await host.run(True)
    await run_until_halt(dut)
    assert pin(dut, 0) == 1, "fifth PUSH into a full FIFO did not time out"
    await host.run(False)
    got = [await host.rx_pop(0) for _ in range(4)]
    assert got == [0x22] * 4, [hex(b) for b in got]


@cocotb.test()
async def test_watchdog_twice(dut):
    host = await boot_regression(dut, "watchdog_twice")
    await host.set_bit(3, 1)
    edges = []
    last = pin(dut, 0)
    for cycle in range(700):
        await RisingEdge(dut.clk)
        now = pin(dut, 0)
        if now != last:
            edges.append(cycle)
        last = now
    gaps = [b - a for a, b in zip(edges, edges[1:])]
    dut._log.info("MEASURED watchdog gaps for WDL=100: %s", gaps)
    assert len(gaps) == 4 and set(gaps) == {gaps[0]}, gaps
    assert 100 <= gaps[0] <= 104, gaps


@cocotb.test()
async def test_host_step(dut):
    host = await boot_regression(dut, "host_step")
    seen = []
    for _ in range(7):
        await host.set_bit(STEP, 1)
        await host.settle(10)
        await host.set_bit(STEP, 0)
        await host.settle(10)
        seen.append((int(dut.uio_oe.value) & 1, pin(dut, 0), int(halted(dut))))
    want = [(1, 0, 0), (1, 1, 0), (1, 0, 0), (1, 0, 0), (1, 0, 0), (1, 1, 0), (1, 1, 1)]
    assert seen == want, seen


@cocotb.test()
async def test_crc_read_after_step(dut):
    host = await boot_regression(dut, "crc_read_after_step")
    await host.run(True)
    await run_until_halt(dut)
    await host.run(False)
    got = [await host.rx_pop(0), await host.rx_pop(0)]
    assert got == [0xFE, 0xFF], [hex(b) for b in got]


async def drive_levels(dut, host: Host, levels: list[int], clocks: int) -> list[int]:
    """Drive P0 levels, one per `clocks`, and sample all pins at the end of each."""
    dut.uio_in.value = levels[0]
    await host.run(True)
    await ClockCycles(dut.clk, 20)
    await host.set_bit(EXT_TRIG, 1)
    out = []
    for level in levels:
        dut.uio_in.value = level
        await ClockCycles(dut.clk, clocks)
        out.append(int(dut.uio_out.value))
    await host.set_bit(EXT_TRIG, 0)
    return out


@cocotb.test()
async def test_sync_nrzi_bits(dut):
    # Six ones, the stuffed zero, two data bits, then seven ones (an error).
    bits = [0, 0, 1, 1, 1, 1, 1, 1, 0, 1, 0, 1, 1, 1, 1, 1, 1, 1, 0, 1, 1, 0, 1, 0]
    levels = []
    line = 0
    for bit in bits:
        line = line if bit else 1 - line
        levels.append(line)
    host = await boot_regression(dut, "sync_nrzi_bits")
    out = await drive_levels(dut, host, levels, 22)
    assert [(v >> 1) & 1 for v in out] == bits, out
    ones = 0
    want_err = []
    want_drop = []
    for bit in bits:
        want_drop.append(int(ones >= 6))
        want_err.append(int(ones >= 6 and bit == 1))
        ones = min(ones + 1, 7) if bit else 0
    assert [(v >> 3) & 1 for v in out] == want_drop, out
    assert [(v >> 2) & 1 for v in out] == want_err, out


@cocotb.test()
async def test_sync_manchester_bits(dut):
    bits = [1, 0, 1, 1, 0, 0, 1, 0, 1, 1, 1, 0, 0, 0, 1, 0]
    broken = 5  # this cell gets no mid-bit transition
    halves = []
    for i, bit in enumerate(bits):
        halves += [bit if i == broken else 1 - bit, bit]
    host = await boot_regression(dut, "sync_manchester_bits")
    cells = (await drive_levels(dut, host, halves, 10))[1::2]
    assert [(v >> 1) & 1 for v in cells] == bits, cells
    assert [(v >> 2) & 1 for v in cells] == [int(i == broken) for i in range(16)], cells
