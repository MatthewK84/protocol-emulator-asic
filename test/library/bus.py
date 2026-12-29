# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""The eight protocol pins as real wires: pull-ups, outside drivers, and a recorder."""

from __future__ import annotations

from collections.abc import Callable
from pathlib import Path

import cocotb
from cocotb.triggers import Event, Timer, ValueChange, with_timeout
from cocotb.utils import get_sim_time

CLOCK_NS = 16.66
SETTLE_NS = 1


class Bus:
    """Resolves each wire from the chip, the devices, and the pull-ups.

    `route` can join wires, such as a transmit pin that reaches a receive pin through a
    transceiver. It maps the resolved levels to the levels the chip reads.
    """

    def __init__(self, dut, pull: int = 0xFF, route: Callable[[int], int] | None = None) -> None:
        self.dut = dut
        self.pull = pull
        self.route = route
        self.drivers: dict[tuple[str, int], int] = {}
        self.changed = Event()
        self.levels = pull
        self.contention: list[str] = []
        self.trace: list[tuple[int, int]] = []
        self.origin = 0.0
        dut.uio_in.value = pull
        for signal in (dut.uio_out, dut.uio_oe):
            cocotb.start_soon(self._watch(signal))

    async def _watch(self, signal) -> None:
        while True:
            await ValueChange(signal)
            await Timer(SETTLE_NS, "ns")
            self._resolve()

    def _outside(self, pin: int) -> int | None:
        values = [v for (_, p), v in self.drivers.items() if p == pin]
        return min(values) if values else None

    def _wire(self, pin: int, oe: int, out: int) -> int:
        chip = (out >> pin) & 1 if (oe >> pin) & 1 else None
        outside = self._outside(pin)
        if chip is None and outside is None:
            return (self.pull >> pin) & 1
        if chip is None or outside is None:
            return outside if chip is None else chip
        if chip != outside:
            self.contention.append(f"P{pin} at {self.now()}")
        return min(chip, outside)

    def _resolve(self) -> None:
        oe, out = int(self.dut.uio_oe.value), int(self.dut.uio_out.value)
        levels = sum(self._wire(pin, oe, out) << pin for pin in range(8))
        if self.route is not None:
            levels = self.route(levels)
        if levels == self.levels:
            return
        self.levels = levels
        self.dut.uio_in.value = levels
        self.trace.append((self.now(), levels))
        self.changed.set()
        self.changed.clear()

    def now(self) -> int:
        """Clocks since the recording started."""
        return round((get_sim_time("ns") - self.origin) / CLOCK_NS)

    def restart(self) -> None:
        """Start a new recording here."""
        self.origin = get_sim_time("ns")
        self._resolve()
        self.trace = [(0, self.levels)]

    def drive(self, name: str, pin: int, value: int | None) -> None:
        """An outside device drives a pin, or lets go of it with None."""
        self.drivers.pop((name, pin), None)
        if value is not None:
            self.drivers[(name, pin)] = value
        self._resolve()

    def level(self, pin: int) -> int:
        return (self.levels >> pin) & 1

    async def edge(self, pin: int, value: int) -> None:
        """Wait until the wire changes to `value`."""
        before = self.level(pin)
        while True:
            await self.changed.wait()
            after = self.level(pin)
            if after != before and after == value:
                return
            before = after

    async def until(self, pin: int, value: int, limit_us: float) -> None:
        """Wait for a level that may already be there."""
        if self.level(pin) != value:
            await with_timeout(self.edge(pin, value), round(limit_us * 1000), "ns")

    def save(self, path: Path, divider: int, end: int | None = None) -> None:
        """Write one byte per sample at 60 MHz / divider, for sigrok's binary reader."""
        path.parent.mkdir(parents=True, exist_ok=True)
        stop = self.now() if end is None else end
        with path.open("wb") as out:
            for (start, value), (after, _) in zip(self.trace, [*self.trace[1:], (stop, 0)]):
                out.write(bytes([value]) * (after // divider - start // divider))
