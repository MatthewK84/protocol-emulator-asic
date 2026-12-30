#!/usr/bin/env python3
# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""Let sigrok read what capture.tcl recorded on the board.

uart.csv must hold the four bytes of test 1, read on the receiving end of the wire.
codec.csv must hold the I2C traffic of test 7, with the audio codec's own answers.
"""

from __future__ import annotations

import argparse
import csv
import subprocess
import sys
import tempfile
from dataclasses import dataclass
from itertools import groupby
from pathlib import Path

import selftest

CLOCK_HZ: int = 60_000_000
UART_BAUD: int = CLOCK_HZ // 16
ADDRESS: int = selftest.CODEC_WRITE >> 1
TX, SDA, RX = 0x01, 0x02, 0x10
CODEC_DECODER, CODEC_KINDS = "i2c:scl=0:sda=1", "i2c=addr-data"
LINE = tuple[str, ...]


@dataclass(frozen=True)
class Recording:
    """One byte per clock from each 8-bit bus."""

    pins: bytes
    out: bytes
    driven: bytes


def column(header: list[str], name: str) -> int:
    """Vivado names a column `uio_in[7:0]`, sometimes with a path in front."""
    for index, title in enumerate(header):
        if title.split("[")[0].split("/")[-1].strip() == name:
            return index
    raise ValueError(f"no column for {name} in {header}")


def load(path: Path) -> Recording:
    with path.open(newline="", encoding="utf-8-sig") as handle:
        rows: list[list[str]] = [row for row in csv.reader(handle) if row]
    if len(rows) < 3:
        raise ValueError(f"{path} holds no samples")
    pins, out, driven = (column(rows[0], name) for name in ("uio_in", "uio_out", "uio_oe"))
    body: list[list[str]] = rows[2:] if rows[1][0].strip().startswith("Radix") else rows[1:]
    return Recording(*(bytes(int(row[index], 16) for row in body) for index in (pins, out, driven)))


def annotations(samples: bytes, decoder: str, kinds: str) -> list[tuple[int, int, str]]:
    """Decode one byte per clock. Returns the first clock, last clock, and text of each reading."""
    with tempfile.TemporaryDirectory() as name:
        trace: Path = Path(name) / "pins.bin"
        trace.write_bytes(samples)
        done = subprocess.run(
            ["sigrok-cli", "-I", f"binary:numchannels=8:samplerate={CLOCK_HZ}", "-i", str(trace),
             "-P", decoder, "-A", kinds, "--protocol-decoder-samplenum"],
            check=True, capture_output=True, text=True, timeout=120,
        )
    found: list[tuple[int, int, str]] = []
    for line in done.stdout.splitlines():
        span, _, rest = line.partition(" ")
        start, end = span.split("-")
        found.append((int(start), int(end), rest.split(": ", 1)[1].strip()))
    return found


def sigrok(samples: bytes, decoder: str, kinds: str) -> LINE:
    return tuple(text for _, _, text in annotations(samples, decoder, kinds))


def write_lines(register: int, value: int) -> LINE:
    """The bus traffic of one codec register write."""
    first: int = register << 1 | value >> 8
    return ("Start", "Write", f"Address write: {ADDRESS:02X}", "ACK", f"Data write: {first:02X}", "ACK",
            f"Data write: {value & 0xFF:02X}", "ACK", "Stop")


def read_lines(register: int, value: int) -> LINE:
    """The bus traffic of one codec register read: low byte, then bit 8."""
    return ("Start", "Write", f"Address write: {ADDRESS:02X}", "ACK", f"Data write: {register << 1:02X}", "ACK",
            "Start repeat", "Read", f"Address read: {ADDRESS:02X}", "ACK", f"Data read: {value & 0xFF:02X}", "ACK",
            f"Data read: {value >> 8:02X}", "NACK", "Stop")


def codec_lines() -> LINE:
    volume: int = selftest.LINE_VOLUME
    return (write_lines(selftest.CODEC_RESET, 0) + read_lines(volume, selftest.LINE_VOLUME_DEFAULT)
            + write_lines(volume, selftest.LINE_VOLUME_TRIAL) + read_lines(volume, selftest.LINE_VOLUME_TRIAL))


def received(recording: Recording) -> bytes:
    """JE7, the far end of the wire from JE1. The wire floats when JE1 is off, so read idle there."""
    return bytes(int(bool(pin & RX) or not on & TX) for pin, on in zip(recording.pins, recording.driven))


def held_by_codec(recording: Recording) -> bytes:
    """1 on each clock where SDA is low although the chip is not driving it.

    A single clock does not count: that is the wire on its way up after the chip lets go.
    """
    low: list[bool] = [not pin & SDA and not on & SDA for pin, on in zip(recording.pins, recording.driven)]
    held: bytearray = bytearray()
    for value, stretch in groupby(low):
        length: int = len(list(stretch))
        held += bytes([int(value and length > 1)]) * length
    return bytes(held)


def check(name: str, got: LINE, want: LINE) -> bool:
    print(f"{'PASS' if got == want else 'FAIL'} {name}: sigrok read {' | '.join(got) or 'nothing'}")
    if got != want:
        print(f"  expected {' | '.join(want)}")
    return got == want


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path, help="the folder that holds uart.csv and codec.csv")
    folder: Path = parser.parse_args().folder
    try:
        uart: Recording = load(folder / "uart.csv")
        codec: Recording = load(folder / "codec.csv")
        heard: LINE = sigrok(received(uart), f"uart:rx=0:baudrate={UART_BAUD}", "uart=rx-data")
        talk: LINE = sigrok(codec.pins, CODEC_DECODER, CODEC_KINDS)
    except (OSError, ValueError, IndexError, subprocess.SubprocessError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    # Tests 2 to 5 move other data over the same wire, so only the first bytes are UART.
    sent: LINE = tuple(f"{byte:02X}" for byte in selftest.UART_BYTES)
    passed: bool = check("uart", heard[: len(sent)], sent)
    passed = check("codec", talk, codec_lines()) and passed
    print(f"The codec held SDA low for {sum(held_by_codec(codec))} clocks while the chip was not driving it.")
    return int(not passed)


if __name__ == "__main__":
    sys.exit(main())
