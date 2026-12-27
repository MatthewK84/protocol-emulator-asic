# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
#
# Golden CRC vectors on real pins through programs/crc_stream.s. GLS-safe.
# Lane 0 sends, the bench loops P0/P1 back to lane 1 and may corrupt one bit.

from dataclasses import dataclass

import cocotb
from cocotb.triggers import RisingEdge

from test import ROOT, Host, pulse_reset, reset_dut_hardened

BIT = 20


@dataclass(frozen=True)
class Code:
    name: str
    width: int
    poly: int
    init: int
    xorout: int
    reflected: bool
    check: int  # published CRC of b"123456789"
    residue: int  # published remainder of any good frame, register bit order


CRC5 = Code("CRC-5/USB", 5, 0x05, 0x1F, 0x1F, True, 0x19, 0x06)
CRC15 = Code("CRC-15/CAN", 15, 0x4599, 0, 0, False, 0x059E, 0)
CRC16 = Code("CRC-16/USB", 16, 0x8005, 0xFFFF, 0xFFFF, True, 0xB4C8, 0xB001)
CCITT = Code("CRC-16/IBM-3740", 16, 0x1021, 0xFFFF, 0, False, 0x29B1, 0)
CRC32 = Code("CRC-32", 32, 0x04C11DB7, 0xFFFFFFFF, 0xFFFFFFFF, True, 0xCBF43926, 0xDEBB20E3)


@dataclass(frozen=True)
class Result:
    sent: int
    edges_on_grid: bool
    frame_clocks: int
    good: bool
    verdict_delay: int


def mirror(value: int, width: int) -> int:
    return int(f"{value:0{width}b}"[::-1], 2)


async def configure(host: Host, code: Code) -> None:
    poly = mirror(code.poly, code.width) if code.reflected else code.poly
    flags = code.width | (0x40 if code.reflected else 0x80)
    for lane, xor in ((0, code.xorout), (1, code.residue)):
        for field, word in enumerate((poly, code.init, xor, flags)):
            await host.write_crc(lane, field, word)


class Wire:
    """Loops the lane 0 pins to lane 1 on every clock and records them."""

    def __init__(self, dut, flip: int | None) -> None:
        self.dut = dut
        self.flip = flip
        self.levels: list[int] = []

    async def run(self) -> None:
        rise = -1
        while True:
            await RisingEdge(self.dut.clk)
            pins = int(self.dut.uio_out.value)
            self.levels.append(pins)
            now = len(self.levels) - 1
            if pins & 2 and rise < 0:
                rise = now
            cell = (now - rise - 2) // BIT if rise >= 0 else -1
            corrupt = int(bool(pins & 2) and self.flip is not None and cell == self.flip)
            self.dut.uio_in.value = ((pins & 3) ^ corrupt) << 4


def analyze(levels: list[int], bits: int) -> Result:
    frame = [i for i, v in enumerate(levels) if v & 2]
    rise, fall = frame[0], frame[-1] + 1
    first = rise + 2
    data = [levels[first + BIT * i + BIT // 2] & 1 for i in range(bits)]
    changes = [i for i in range(first + 1, fall) if (levels[i] ^ levels[i - 1]) & 1]
    done = next(i for i in range(fall, len(levels)) if levels[i] & 0xC0)
    return Result(
        sent=sum(bit << i for i, bit in enumerate(data)),
        edges_on_grid=all((i - first) % BIT == 0 for i in changes),
        frame_clocks=fall - rise,
        good=bool(levels[done] & 0x40),
        verdict_delay=done - fall,
    )


async def boot(dut, code: Code) -> Host:
    await pulse_reset(dut)
    host = Host(dut, gap=3)
    text = (ROOT / "programs" / "crc_stream.hex").read_text(encoding="utf-8")
    words = [int(tok, 16) for tok in text.split()]
    for addr, word in enumerate(words):
        if word != 0:
            await host.write_imem_word(addr, word)
    await configure(host, code)
    return host


async def send(dut, host: Host, code: Code, payload: bytes, bits: int, flip: int | None) -> Result:
    """Send one frame of up to 16 payload bits; the FIFO holds all of it."""
    await host.eng_reset()
    data = payload if code.reflected else bytes(mirror(b, 8) for b in payload)
    for byte in (bits, code.width, *data):
        await host.tx_push(0, byte)
    await host.start(0x03)
    wire = Wire(dut, flip)
    task = cocotb.start_soon(wire.run())
    await host.set_bit(3, 1)
    for _ in range(40 + BIT * (bits + code.width + 4)):
        await RisingEdge(dut.clk)
        if int(dut.uo_out.value) & 0x0C == 0x0C:
            break
    else:
        raise AssertionError(f"{code.name}: lanes did not halt")
    task.cancel()
    await host.set_bit(3, 0)
    result = analyze(wire.levels, bits + code.width)
    report = [await host.rx_pop(1) for _ in range(3)]
    assert report[0] == int(not result.good), (code.name, report)
    assert result.frame_clocks == (bits + code.width) * BIT + 2, result
    assert result.edges_on_grid, f"{code.name}: a data edge is off the {BIT}-clock grid"
    return result


def model(code: Code, payload: bytes, bits: int) -> int:
    """Textbook bitwise CRC, independent of the RTL. Returns bits in wire order."""
    top = 1 << (code.width - 1)
    reg = code.init
    for i in range(bits):
        shift = i % 8 if code.reflected else 7 - i % 8
        feed = ((payload[i // 8] >> shift) & 1) ^ int(bool(reg & top))
        reg = ((reg << 1) & (2 * top - 1)) ^ (code.poly if feed else 0)
    return mirror(reg ^ code.xorout, code.width)


async def check_code(dut, code: Code) -> None:
    await reset_dut_hardened(dut)
    value = model(code, b"123456789", 72)
    assert (value if code.reflected else mirror(value, code.width)) == code.check, code.name
    host = await boot(dut, code)
    payload = b"Z7"
    good = await send(dut, host, code, payload, 16, None)
    assert good.good, f"{code.name}: rejected a good frame"
    assert good.sent >> 16 == model(code, payload, 16), hex(good.sent)
    delays = {good.verdict_delay}
    for flip in (0, 7, 15, 16, 16 + code.width - 1):
        bad = await send(dut, host, code, payload, 16, flip)
        assert not bad.good, f"{code.name}: missed a flip of wire bit {flip}"
        delays.add(bad.verdict_delay)
    assert len(delays) == 1, delays
    dut._log.info("MEASURED %s frame end to verdict=%d clocks", code.name, good.verdict_delay)


@cocotb.test()
async def test_crc5_usb(dut):
    await check_code(dut, CRC5)
    host = await boot(dut, CRC5)
    for token, packet in ((0x000, 0x1000), (0x001, 0xE801)):
        sent = await send(dut, host, CRC5, token.to_bytes(2, "little"), 11, None)
        assert sent.good and sent.sent == packet, hex(sent.sent)


@cocotb.test()
async def test_crc15_can(dut):
    await check_code(dut, CRC15)


@cocotb.test()
async def test_crc16_usb(dut):
    await check_code(dut, CRC16)


@cocotb.test()
async def test_crc16_ccitt(dut):
    await check_code(dut, CCITT)


@cocotb.test()
async def test_crc32_ethernet(dut):
    await check_code(dut, CRC32)
