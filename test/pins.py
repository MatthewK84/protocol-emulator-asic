# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""Shared helpers for tests that wire the two lanes together on real pins."""

from __future__ import annotations

from collections.abc import Callable

from cocotb.triggers import RisingEdge
from test import ROOT, Host, pulse_reset


async def boot(dut, program: str) -> Host:
    """Reset, then load a program through the host port. SRAM keeps old words."""
    await pulse_reset(dut)
    host = Host(dut, gap=1)  # writes work at one clock per SCK phase
    text = (ROOT / "programs" / program).read_text(encoding="utf-8")
    for addr, token in enumerate(text.split()):
        await host.write_imem_word(addr, int(token, 16))
    host.gap = 3
    return host


async def reflected_crc(host: Host, width: int, poly: int, residue: int) -> None:
    """Reflected code with an all-ones preset and XOR; lane 1 checks the residue."""
    ones = (1 << width) - 1
    for lane, xor in ((0, ones), (1, residue)):
        for field, word in enumerate((poly, ones, xor, 0x40 | width)):
            await host.write_crc(lane, field, word)


class Wire:
    """Drives uio_in from `route(outputs)` on every clock and records the pins."""

    def __init__(self, dut, route: Callable[[int], int]) -> None:
        self.dut = dut
        self.route = route
        self.pins: list[int] = []
        self.enables: list[int] = []

    async def run(self) -> None:
        while True:
            await RisingEdge(self.dut.clk)
            pins = int(self.dut.uio_out.value)
            self.pins.append(pins)
            self.enables.append(int(self.dut.uio_oe.value))
            self.dut.uio_in.value = self.route(pins)


async def wait_uio(dut, mask: int, clocks: int) -> None:
    """Wait until any pin in `mask` is high."""
    for _ in range(clocks):
        await RisingEdge(dut.clk)
        if int(dut.uio_out.value) & mask:
            return
    raise AssertionError(f"no pin in {mask:#04x} rose within {clocks} clocks")
