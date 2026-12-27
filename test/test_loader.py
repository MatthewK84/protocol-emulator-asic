# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
#
# host/pe_loader.py, unmodified, against the RTL pins. It writes and reads all 256
# words at the documented SPI rate, which is too long for the gate-level run.

import sys
from collections.abc import Callable

import cocotb
from cocotb.task import bridge, resume
from cocotb.triggers import ClockCycles
from test import ROOT, reset_dut_hardened

sys.path.insert(0, str(ROOT / "host"))
import pe_loader  # noqa: E402  (needs the path above)

SPI_CLOCKS = 5


class RtlPort:
    """Port object for the loader. `wait` and `read` run the simulator."""

    def __init__(self, dut) -> None:
        self.dut = dut
        self.ui = pe_loader.CS_N
        self.stuck_miso = False

    def write(self, value: int) -> None:
        self.ui = value  # driven by the next wait; no clock passes in between

    @resume
    async def read(self) -> int:
        return int(self.dut.uo_out.value) | int(self.stuck_miso)

    @resume
    async def wait(self) -> None:
        self.dut.ui_in.value = self.ui
        await ClockCycles(self.dut.clk, SPI_CLOCKS)


async def loop_lanes(dut) -> None:
    while True:
        await ClockCycles(dut.clk, 1)
        dut.uio_in.value = (int(dut.uio_out.value) & 0x0F) << 4


def error_of(action: Callable[..., int], *args: object) -> str:
    try:
        action(*args)
    except pe_loader.LoaderError as error:
        return str(error)
    return ""


def session(port: RtlPort) -> None:
    text = (ROOT / "programs" / "uart_loop.hex").read_text(encoding="utf-8")
    words = pe_loader.parse_hex(text)
    chip = pe_loader.Chip(port)
    chip.write_word(200, 0x1234)  # left over from before a power loss
    port.stuck_miso = True
    assert error_of(chip.load, words) == "chip ID is FFFF, expected D2C2"
    port.stuck_miso = False
    assert chip.load(words) == pe_loader.image_crc(words)
    assert chip.pop(1) == -1
    chip.push(0, 0xA7)
    chip.start(3)
    replies = [chip.pop(1) for _ in range(4)]  # the byte takes about 200 clocks
    assert max(replies) == 0xA7, replies
    assert chip.fault() == 0
    chip.run(False)
    chip.write_word(200, 0x1234)
    found = error_of(chip.verify, words)
    assert found == "1 of 256 words differ, first at 200: wrote 0000, read 1234"


@cocotb.test()
async def test_load_verify_and_run(dut):
    await reset_dut_hardened(dut)
    wire = cocotb.start_soon(loop_lanes(dut))
    await bridge(session)(RtlPort(dut))
    wire.cancel()
