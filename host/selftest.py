# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""Run pe_loader.start() without a board: `micropython host/selftest.py`.

Replaces the Tiny Tapeout SDK with stubs and the chip with a model of its host port.
This checks that the loader runs on a MicroPython interpreter and calls the SDK in
the right order. test/test_loader.py checks the protocol itself, against the RTL.
"""

import sys
import time


class ChipModel:
    """The host commands the loader uses, one bit per SCK edge."""

    def __init__(self) -> None:
        self.ui: int = 0
        self.miso: int = 0
        self.mem: list[list[int]] = [[0xDEAD] * 256, [0xDEAD] * 256]
        self.log: list[str] = []
        self.bits: list[int] = []
        self.out: list[int] = []

    def drive(self, ui: int) -> None:
        before: int = self.ui
        self.ui = ui
        if ui & 0x08 and not before & 0x08:
            self.log.append("run")
        if ui & 0x02:
            self.bits = []
            self.out = []
            return
        if ui & 0x01 and not before & 0x01:
            self.bits.append((ui >> 2) & 1)
            if len(self.bits) % 8 == 0:
                self.byte_done()
        if before & 0x01 and not ui & 0x01:
            self.miso = self.out.pop(0) if self.out else 0

    def answer(self, value: int) -> None:
        self.out = [(value >> i) & 1 for i in range(15, -1, -1)]

    def byte_done(self) -> None:
        data: list[int] = []
        for i in range(0, len(self.bits), 8):
            text: str = "".join([str(b) for b in self.bits[i : i + 8]])
            data.append(int(text, 2))
        if data == [0x01]:
            self.answer(0xD2C2)
        elif len(data) == 3 and data[0] == 0x14:
            self.answer(self.mem[data[1]][data[2]])
        elif len(data) == 4 and data[0] == 0x02:
            for copy in self.mem:
                copy[data[1]] = (data[2] << 8) | data[3]
        elif data == [0x0A]:
            self.log.append("engine reset")
        elif len(data) == 2 and data[0] in (0x08, 0x09):
            self.log.append("%s %d" % ("start" if data[0] == 0x08 else "halt", data[1]))


class Pins:
    def __init__(self, get, put) -> None:
        self.get = get
        self.put = put

    @property
    def value(self) -> int:
        return self.get()

    @value.setter
    def value(self, new: int) -> None:
        self.put(new)


class Project:
    def __init__(self, log: list[str]) -> None:
        self.log = log

    def enable(self) -> None:
        self.log.append("enable")


class Shuttle:
    pass


class Board:
    """The SDK calls that host/README.md lists."""

    def __init__(self, project: str) -> None:
        self.chip = ChipModel()
        self.mode: int = 0
        self.shuttle = Shuttle()
        setattr(self.shuttle, project, Project(self.chip.log))
        self.ui_in = Pins(lambda: self.chip.ui, self.chip.drive)
        self.uo_out = Pins(lambda: self.chip.miso, None)
        self.uio_oe_pico = Pins(None, lambda v: self.chip.log.append("uio %d" % v))

    def clock_project_PWM(self, hz: int) -> None:
        self.chip.log.append("clock %d" % hz)

    def reset_project(self, on: bool) -> None:
        self.chip.log.append("reset %d" % on)


class Module:
    pass


def install(board: Board) -> None:
    names: tuple = ("ttboard", "ttboard.demoboard", "ttboard.mode")
    modules: list = [Module() for _ in names]
    modules[1].DemoBoard = Module()
    modules[1].DemoBoard.get = lambda: board
    modules[2].RPMode = Module()
    modules[2].RPMode.ASIC_RP_CONTROL = 1
    modules[0].demoboard = modules[1]
    modules[0].mode = modules[2]
    for name, module in zip(names, modules):
        sys.modules[name] = module


def main() -> None:
    here: str = __file__.rsplit("/", 1)[0] if "/" in __file__ else "."
    sys.path.insert(0, here)
    if not hasattr(time, "sleep_ms"):  # CPython
        time.sleep_ms = lambda ms: time.sleep(ms / 1000)
        time.sleep_us = lambda us: time.sleep(us / 1000000)
    import pe_loader

    board = Board(pe_loader.PROJECT)
    install(board)
    path: str = here + "/../programs/uart_loop.hex"
    pe_loader.start(path, 3)
    with open(path) as source:
        words: list[int] = pe_loader.parse_hex(source.read())
    assert board.chip.mem == [words, words]
    assert board.mode == 1
    want: list[str] = ["enable", "uio 0", "clock 10000000", "reset 1", "reset 0"]
    want += ["halt 3", "engine reset", "start 3", "run"]
    assert board.chip.log == want, board.chip.log
    slow = pe_loader.BoardPort(board, 1000)
    assert slow.wait_us == 5001
    print("SELFTEST PASS")


main()
