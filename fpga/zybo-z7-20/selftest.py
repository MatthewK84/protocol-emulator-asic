#!/usr/bin/env python3
# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""Write the self-test script ROM from the published programs.

Each ROM word is {op[3:0], a[7:0], b[7:0]}; rtl/selftest.v runs it. The programs
load over the host SPI port and every word is read back before it runs.
"""

from __future__ import annotations

import argparse
import sys
from dataclasses import dataclass
from pathlib import Path

ROOT: Path = Path(__file__).resolve().parents[2]
ROM_WORDS: int = 4096
IMEM_WORDS: int = 256
LANE1_PC: int = 128
OP_END, OP_TEST, OP_SEND, OP_EXPECT, OP_RUN, OP_WAIT = range(6)
ID, WR_IMEM, RD_IMEM, TX_PUSH, RX_POP = 0x01, 0x02, 0x03, 0x06, 0x07
START, ENG_RST, WR_CRC, TX_BURST, BUF_CFG = 0x08, 0x0A, 0x0C, 0x0F, 0x11
HALTED: dict[int, int] = {1: 0x04, 3: 0x0C}
L1_RX_READY: int = 0x20
UART_BYTES: tuple[int, ...] = (0x00, 0xFF, 0xA7, 0x55)
SPI_BYTES: tuple[int, ...] = (0xC3, 0x5A)
# SSM2603 audio codec, data sheet rev. C: address 0x1A, 7-bit register, 9-bit value.
CODEC_WRITE, CODEC_READ = 0x34, 0x35
LINE_VOLUME, CODEC_RESET = 0x00, 0x0F
LINE_VOLUME_DEFAULT: int = 0x097
LINE_VOLUME_TRIAL: int = 0x01F


@dataclass(frozen=True)
class Test:
    """A program, the lanes it runs on, and what to push and expect."""

    program: str
    kind: str


def word(op: int, a: int = 0, b: int = 0) -> int:
    return (op << 16) | (a << 8) | b


def frame(send: list[int], expect: list[int] | None = None) -> list[int]:
    """One chip-select frame: bytes to send, then replies to check."""
    replies: list[int] = expect if expect is not None else []
    steps: list[tuple[int, int]] = [(OP_SEND, b) for b in send]
    steps += [(OP_EXPECT, b) for b in replies]
    last: int = len(steps) - 1
    return [word(op, int(i == last), b) for i, (op, b) in enumerate(steps)]


def read_hex(path: Path) -> list[int]:
    words: list[int] = [int(token, 16) for token in path.read_text(encoding="utf-8").split()]
    if len(words) != IMEM_WORDS:
        raise ValueError(f"{path} has {len(words)} words, expected {IMEM_WORDS}")
    return words


def used(words: list[int]) -> int:
    return max((i + 1 for i, value in enumerate(words) if value != 0), default=0)


def load(image: list[int]) -> list[int]:
    """Write then read back every word each lane can reach."""
    addresses: list[int] = list(range(used(image[:LANE1_PC])))
    addresses += [LANE1_PC + i for i in range(used(image[LANE1_PC:]))]
    script: list[int] = []
    for addr in addresses:
        script += frame([WR_IMEM, addr, image[addr] >> 8, image[addr] & 0xFF])
    for addr in addresses:
        script += frame([RD_IMEM, addr], [image[addr] >> 8, image[addr] & 0xFF])
    return script


def run(mask: int) -> list[int]:
    """Start the lanes, run until all of them halt, then stop."""
    script: list[int] = frame([ENG_RST]) + frame([START, mask])
    return script + [word(OP_RUN, 0, 1), word(OP_WAIT, HALTED[mask], HALTED[mask]), word(OP_RUN)]


def uart_test() -> list[int]:
    script: list[int] = []
    for byte in UART_BYTES:
        script += frame([TX_PUSH, 0, byte]) + run(3) + frame([RX_POP, 1], [byte])
    return script


def spi_test() -> list[int]:
    script: list[int] = []
    for byte in SPI_BYTES:
        script += frame([TX_PUSH, 0, byte]) + run(1) + frame([RX_POP, 0], [byte])
    return script


def wire_frame_test() -> list[int]:
    """Two of the five frames are good, and each pushes a two-byte timestamp."""
    script: list[int] = []
    for lane in (0, 1):
        script += frame([WR_CRC, lane, 3, 0, 0, 0, 8])
    script += run(3)
    for _ in range(4):
        script += [word(OP_WAIT, L1_RX_READY, L1_RX_READY)] + frame([RX_POP, 1, 0])
    return script + [word(OP_WAIT, L1_RX_READY, 0)]


def i2c(stream: list[int], reply: list[int]) -> list[int]:
    """Send one byte stream to i2c_regs.s, run it, and check what it pushes."""
    script: list[int] = frame([TX_BURST, 0, *stream]) + run(1)
    for byte in reply:
        script += frame([RX_POP, 0], [byte])
    return script


def codec_write(register: int, value: int) -> list[int]:
    return i2c([3, CODEC_WRITE, register << 1 | value >> 8, value & 0xFF, 0], [0])


def codec_read(register: int, value: int) -> list[int]:
    """The codec sends bits 7 to 0 first, then bit 8."""
    stream: list[int] = [2, CODEC_WRITE, register << 1, 0x82, CODEC_READ, 0]
    return i2c(stream, [value & 0xFF, value >> 8, 0])


def codec_test() -> list[int]:
    """Reset the codec, read a default from the data sheet, change it, and read it back."""
    script: list[int] = frame([BUF_CFG, 1, 0])
    script += codec_write(CODEC_RESET, 0) + codec_read(LINE_VOLUME, LINE_VOLUME_DEFAULT)
    script += codec_write(LINE_VOLUME, LINE_VOLUME_TRIAL) + codec_read(LINE_VOLUME, LINE_VOLUME_TRIAL)
    return script


TESTS: tuple[Test, ...] = (
    Test("uart_loop", "uart"),
    Test("spi_mode0", "spi"),
    Test("spi_mode1", "spi"),
    Test("spi_mode2", "spi"),
    Test("spi_mode3", "spi"),
    Test("wire_frame", "wire_frame"),
    Test("i2c_regs", "codec"),
)


def body(kind: str) -> list[int]:
    if kind == "uart":
        return uart_test()
    if kind == "spi":
        return spi_test()
    if kind == "wire_frame":
        return wire_frame_test()
    if kind == "codec":
        return codec_test()
    raise ValueError(f"unknown test kind {kind}")


def build() -> list[int]:
    script: list[int] = []
    for number, test in enumerate(TESTS, start=1):
        image: list[int] = read_hex(ROOT / "programs" / f"{test.program}.hex")
        script.append(word(OP_TEST, number))
        script += frame([ID], [0xD2, 0xC2]) + load(image) + body(test.kind)
    script.append(word(OP_END, len(TESTS)))
    if len(script) > ROM_WORDS:
        raise ValueError(f"script needs {len(script)} words, the ROM holds {ROM_WORDS}")
    return script


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("-o", "--out", type=Path, required=True)
    args = parser.parse_args()
    script: list[int] = build()
    padded: list[int] = script + [word(OP_END)] * (ROM_WORDS - len(script))
    args.out.write_text("".join(f"{value:05X}\n" for value in padded), encoding="utf-8")
    print(f"{args.out}: {len(script)} of {ROM_WORDS} words, {len(TESTS)} tests")
    return 0


if __name__ == "__main__":
    sys.exit(main())
