# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""The two RFID tag writers, against tag models that see only the 125 kHz field.

They run like the programs in test_library.py. They have their own file because the field
is slow: one write is 25 to 34 ms, or up to two million clocks.
"""

from __future__ import annotations

from collections.abc import Awaitable, Callable
from pathlib import Path

import cocotb
from library import models, specs
from library.bus import Bus
from test_library import record, rig


def packed(bits: list[int]) -> bytes:
    """The number of bits, then the bits, first bit on top."""
    size = -(-len(bits) // 8)
    return bytes([len(bits)]) + (models.number_of(bits) << 8 * size - len(bits)).to_bytes(size, "big")


async def run_t55xx(dut, image: Path, strict: bool) -> Bus:
    r = await rig(dut, image, strict)
    tag = models.T55xxTag(r.bus, 0)
    r.device(tag.run())
    # 4 ms for the tag to wake up, one write, then 6 ms while the tag programs itself.
    before, after = (2, 3) if strict else (1, 1)
    write = packed(models.t55xx_write(0, specs.TAG_CONFIG))
    await r.start(bytes([before, *write, after, 0, 0]))
    await r.halted(2_000_000)
    if strict:
        assert tag.blocks == {0: specs.TAG_CONFIG}
    return r.bus


async def run_em4305(dut, image: Path, strict: bool) -> Bus:
    r = await rig(dut, image, strict)
    tag = models.Em4305Tag(r.bus, 0)
    r.device(tag.run())
    # The tag needs 11 ms to program itself.
    after = 6 if strict else 2
    await r.start(bytes([2, *packed(models.em4305_write(4, specs.EM_CONFIG)), after, 0, 0]))
    await r.halted(2_600_000)
    if strict:
        assert tag.words == {4: specs.EM_CONFIG}
    return r.bus


SCENARIOS: dict[str, Callable[..., Awaitable[Bus]]] = {"t55xx": run_t55xx, "em4305": run_em4305}


@cocotb.test()
@cocotb.parametrize(name=[cocotb.Param(s, name=s) for s in SCENARIOS], planted=[False, True])
async def test_tag(dut, name: str, planted: bool) -> None:
    await record(dut, SCENARIOS[name], name, planted)
