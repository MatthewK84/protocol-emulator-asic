# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""Protocol library: each program against a separately written device on the real pins.

Every scenario runs twice. The program must satisfy the device. The same program with one
planted mistake (test/faults/) is recorded only, and scripts/sigrok_check.py must refuse it.
"""

from __future__ import annotations

import os
from collections.abc import Awaitable, Callable, Coroutine
from pathlib import Path

import cocotb
from cocotb.triggers import ClockCycles
from library import models, specs
from library.bus import Bus
from test_buffers import (
    RX,
    RX_LANE1,
    RX_ON,
    TX_ON,
    burst_read,
    burst_write,
    configure,
    level,
)

from test import GATES, ROOT, Host, pulse_reset, reset_dut_hardened

TRACES = Path(os.environ.get("TRACE_DIR", "output/traces"))
FAULTS = Path(__file__).resolve().parent / "faults"
CRC8_1WIRE = (0x8C, 0, 0, 0x40 | 8)
USB_CRC = (0xA001, 0xFFFF, 0xFFFF, 0x40 | 16)
USB_RX_CRC = (0xA001, 0xFFFF, 0xB001, 0x40 | 16)
PARITY_EVEN = (1, 0, 0, 1)
PARITY_ODD = (1, 1, 0, 1)
CRC32 = (0xEDB88320, 0xFFFFFFFF, 0xFFFFFFFF, 0x40 | 32)
CAN_TX_CRC = (0x4599, 0, 0, 15)
CAN_RX_CRC = (0x4599, 0, 0x4599, 15)
LANE0_HALTED = 0x04


class Rig:
    """The chip with one program loaded, its host, and the wires."""

    def __init__(self, dut, host: Host, bus: Bus, strict: bool) -> None:
        self.dut, self.host, self.bus, self.strict = dut, host, bus, strict

    def device(self, model: Coroutine) -> None:
        cocotb.start_soon(model if self.strict else self._tolerate(model))

    async def _tolerate(self, model: Awaitable[None]) -> None:
        """A planted mistake may upset the device. Only sigrok's verdict counts then."""
        try:
            await model
        except AssertionError as error:
            self.dut._log.info("device refused the planted mistake: %s", error)

    async def start(self, tx: bytes, mask: int = 1) -> None:
        self.host.gap = 4
        if tx:
            await burst_write(self.host, 0, tx)
        await self.host.eng_reset()
        await self.host.start(mask)
        self.bus.restart()
        await self.host.set_bit(3, 1)

    async def halted(self, limit: int) -> None:
        for _ in range(limit // 64):
            await ClockCycles(self.dut.clk, 64)
            if int(self.dut.uo_out.value) & LANE0_HALTED:
                return
        raise AssertionError(f"still running after {limit} clocks")

    async def received(self, lane: int = 0) -> bytes:
        self.host.gap = 4
        count, overflow = await level(self.host, RX)
        assert not overflow
        return await burst_read(self.host, lane, count)


async def rig(dut, image: Path, strict: bool, crc: dict[int, tuple[int, ...]] | None = None,
              ctl: int = TX_ON | RX_ON, route: Callable[[int], int] | None = None, pull: int = 0xFF) -> Rig:
    await pulse_reset(dut)
    host = Host(dut, gap=1)
    for addr, token in enumerate(image.read_text(encoding="utf-8").split()):
        await host.write_imem_word(addr, int(token, 16))
    host.gap = 4
    for lane, words in (crc or {}).items():
        for field, word in enumerate(words):
            await host.write_crc(lane, field, word)
    await configure(host, ctl)
    return Rig(dut, host, Bus(dut, pull, route), strict)


async def run_ws2812(dut, image: Path, strict: bool) -> Bus:
    r = await rig(dut, image, strict)
    strip = models.LedStrip(r.bus, 0)
    r.device(strip.run())
    await r.start(specs.LEDS)
    await r.halted(60_000)
    if strict:
        assert strip.data() == specs.LEDS
    return r.bus


async def run_onewire(dut, image: Path, strict: bool) -> Bus:
    r = await rig(dut, image, strict, crc={0: CRC8_1WIRE})
    sensor = models.OneWireSensor(r.bus, 0, specs.SENSOR_SERIAL, specs.SCRATCHPAD)
    r.device(sensor.run())
    await r.start(bytes([1, 0x41, 0x33, 0x88, 1, 0x42, 0xCC, 0xBE, 0x89, 0]))
    await r.halted(1_600_000)
    if strict:
        rom = specs.SENSOR_SERIAL + bytes([models.crc8_maxim(specs.SENSOR_SERIAL)])
        pad = specs.SCRATCHPAD + bytes([models.crc8_maxim(specs.SCRATCHPAD)])
        assert await r.received() == b"\0" + rom + b"\0" + b"\0" + pad + b"\0"
        assert sensor.commands[:1] == [0x33]
    return r.bus


async def run_i2c_regs(dut, image: Path, strict: bool) -> Bus:
    r = await rig(dut, image, strict)
    memory = models.I2cMemory(r.bus, 0, 1, specs.I2C_ADDRESS, stretch_us=4)
    r.device(memory.run())
    write, read = specs.I2C_ADDRESS << 1, specs.I2C_ADDRESS << 1 | 1
    # Write 2 bytes at 0x10, then set the address again and read 3 back.
    await r.start(bytes([4, write, 0x10, 0xC0, 0xDE, 2, write, 0x10, 0x83, read, 0]))
    await r.halted(60_000)
    await ClockCycles(dut.clk, 200)
    if strict:
        assert memory.memory[0x10:0x12] == b"\xc0\xde"
        assert await r.received() == b"\xc0\xde\x12\x00"
        assert (memory.starts, memory.stops) == (3, 1)
        assert not r.bus.contention
    return r.bus


async def run_spi_target(dut, image: Path, strict: bool) -> Bus:
    r = await rig(dut, image, strict)
    host = models.SpiHost(r.bus, 2.0, idle=0)
    await r.start(b"")
    await ClockCycles(dut.clk, 40)
    flash = await host.exchange(b"\x9f\0\0\0")
    status = await host.exchange(b"\x05\0")
    if strict:
        assert flash[1:] == specs.FLASH_ID, flash.hex()
        assert status[1] == 0
        assert await r.received() == b"\x9f\x05"
        assert not r.bus.contention
    return r.bus


def swd_request(read: bool, address: int) -> int:
    """Start, APnDP, RnW, A2, A3, parity, stop, park, first bit lowest."""
    a2, a3 = address >> 2 & 1, address >> 3 & 1
    parity = read ^ a2 ^ a3
    return 1 | read << 2 | a2 << 3 | a3 << 4 | parity << 5 | 1 << 7


async def run_swd(dut, image: Path, strict: bool) -> Bus:
    r = await rig(dut, image, strict, crc={0: PARITY_EVEN})
    target = models.SwdTarget(r.bus, specs.SWD_IDCODE)
    r.device(target.run())
    reset = bytes([18]) + b"\xff" * 7 + b"\x9e\xe7" + b"\xff" * 7 + b"\0\0"
    power_up = specs.SWD_POWER_UP
    await r.start(
        reset + bytes([swd_request(True, 0), swd_request(False, 4)]) + power_up.to_bytes(4, "little")
        + bytes([1, 0, swd_request(True, 4), 1, 0, 0])
    )
    await r.halted(40_000)
    if strict:
        want = b"\x20" + specs.SWD_IDCODE.to_bytes(4, "little") + b"\0"
        want += b"\x20" + b"\x20" + power_up.to_bytes(4, "little") + b"\0"
        assert await r.received() == want
        assert target.writes == [(1, power_up)]
        assert not r.bus.contention
    return r.bus


async def run_ps2_keyboard(dut, image: Path, strict: bool) -> Bus:
    r = await rig(dut, image, strict, crc={0: PARITY_ODD})
    pc = models.Ps2Host(r.bus, 0, 1)
    r.device(pc.run())
    await r.start(specs.KEYS)
    await ClockCycles(dut.clk, 4 * 60_000)
    if strict:
        assert bytes(pc.received) == specs.KEYS
        assert not r.bus.contention
    return r.bus


async def run_uart_tx(dut, image: Path, strict: bool) -> Bus:
    r = await rig(dut, image, strict)
    await r.start(bytes([specs.UART_BYTE]))
    await r.halted(2_000)
    await ClockCycles(dut.clk, 100)
    if strict:
        # 0xA6 is 01100101 on the wire. Every bit lasts exactly 16 clocks.
        first = r.bus.trace[1][0]
        edges = [(t - first, v & 1) for t, v in r.bus.trace[1:]]
        assert edges == [(0, 0), (32, 1), (64, 0), (96, 1), (112, 0), (128, 1)], edges
    return r.bus


def spi_wires(levels: int) -> int:
    """MOSI wired back to MISO."""
    return levels & ~4 | (levels & 2) << 1


async def run_spi(dut, image: Path, strict: bool) -> Bus:
    r = await rig(dut, image, strict, route=spi_wires)
    await r.start(bytes([specs.SPI_BYTE]))
    await r.halted(2_000)
    if strict:
        assert await r.received() == bytes([specs.SPI_BYTE])
    return r.bus


async def run_usb_ls(dut, image: Path, strict: bool) -> Bus:
    """A SETUP data packet and an ACK. Lane 1 receives both."""
    r = await rig(dut, image, strict, crc={0: USB_CRC, 1: USB_RX_CRC}, ctl=TX_ON | RX_ON | RX_LANE1,
                  route=lambda pins: pins & 0x0F | (pins & 3) << 4)
    data = specs.USB_SETUP
    await r.start(bytes([16 + 8 * len(data), 66, 0xC3]) + data + bytes([16, 2, 0xD2]), mask=3)
    await ClockCycles(dut.clk, 8_000)
    if strict:
        got = await r.received(lane=1)
        assert got[:9] == b"\xc3" + data and got[11:] == b"\0\xd2\0", got.hex()
    return r.bus


async def run_jtag_idcode(dut, image: Path, strict: bool) -> Bus:
    r = await rig(dut, image, strict, route=lambda pins: pins & 0x87 | (pins & 7) << 4 | pins >> 4 & 8)
    await r.start(bytes([4, 1]), mask=3)
    await r.halted(5_000)
    if strict:
        assert await r.received() == specs.JTAG_IDCODE.to_bytes(4, "little")
    return r.bus


def can_wires(levels: int) -> int:
    """One bus: every transmitter can pull it low, and both receive pins see it."""
    line = levels & levels >> 1 & levels >> 5 & 1
    return levels & ~0b10010 | line << 1 | line << 4


def can_image(identifier: int, data: bytes) -> bytes:
    """What the host sends for one frame: the bit count, then the bits, first bit on top."""
    bits = models.can_body(identifier, data)
    text = "".join(map(str, bits)).ljust(-(-len(bits) // 8) * 8, "1")
    return bytes([len(bits)]) + int(text, 2).to_bytes(len(text) // 8, "big")


async def run_can(dut, image: Path, strict: bool) -> Bus:
    r = await rig(dut, image, strict, crc={0: CAN_TX_CRC, 1: CAN_RX_CRC}, route=can_wires)
    node = models.CanNode(r.bus, 1, rate_error=0.004)
    r.device(node.run())
    await r.start(can_image(specs.CAN_ID, specs.CAN_DATA) + can_image(0x2AA, b"") + b"\0", mask=3)
    await r.halted(60_000)
    await ClockCycles(dut.clk, 1500)
    if strict:
        assert node.frames == [(specs.CAN_ID, specs.CAN_DATA), (0x2AA, b"")]
        assert await r.received() == b"\0\0"
    return r.bus


def mdio_frame(clause: int, code: int, port: int, where: int, data: int | None = None) -> bytes:
    """Start, operation, two addresses, turnaround, and the data of a write."""
    head = (clause == 22) << 14 | code << 12 | port << 7 | where << 2 | 2
    return head.to_bytes(2, "big") + (b"" if data is None else data.to_bytes(2, "big"))


async def run_mdio(dut, image: Path, strict: bool) -> Bus:
    r = await rig(dut, image, strict)
    port = specs.PHY_ADDRESS
    phy = models.MdioPhy(r.bus, 0, 1, port, {0: 0x3100, 2: specs.PHY_ID[0], 3: specs.PHY_ID[1]})
    phy.extended[(1, 8)] = 0x9C5A
    r.device(phy.run())
    await r.start(
        mdio_frame(22, 1, port, 0, 0x1200) + mdio_frame(22, 2, port, 2) + mdio_frame(22, 2, port, 3)
        + mdio_frame(45, 0, port, 1, 8) + mdio_frame(45, 3, port, 1)
    )
    await r.halted(200_000)
    if strict:
        assert phy.registers[0] == 0x1200
        assert await r.received() == bytes.fromhex("2000 5c90 9c5a")
        assert not r.bus.contention
    return r.bus


def tft_command(command: int, data: bytes = b"") -> bytes:
    return bytes([1, command]) + (bytes([0x80 | len(data)]) + data if data else b"")


async def run_st7735(dut, image: Path, strict: bool) -> Bus:
    r = await rig(dut, image, strict)
    panel = models.TftPanel(r.bus)
    r.device(panel.run())
    (left, right), (top, bottom) = specs.TFT_WINDOW
    pixels = b"".join(color.to_bytes(2, "big") for color in specs.TFT_PIXELS)
    await r.start(
        tft_command(0x3A, b"\x05") + tft_command(0x36, b"\xc8") + tft_command(0x29)
        + tft_command(0x2A, bytes([0, left, 0, right])) + tft_command(0x2B, bytes([0, top, 0, bottom]))
        + tft_command(0x2C, pixels) + tft_command(0x00) + b"\0"
    )
    await r.halted(20_000)
    if strict:
        where = [(x, y) for y in range(top, bottom + 1) for x in range(left, right + 1)]
        assert panel.pixels == dict(zip(where, specs.TFT_PIXELS))
        assert panel.registers[0x3A] == [5] and panel.registers[0x36] == [0xC8]
        assert panel.commands == [0x3A, 0x36, 0x29, 0x2A, 0x2B, 0x2C, 0x00]
    return r.bus


async def run_usb_power_delivery(dut, image: Path, strict: bool) -> Bus:
    """The resistors on CC hold a quiet line below the receiver's threshold, so it reads 0."""
    r = await rig(dut, image, strict, crc={0: CRC32}, pull=0xFE)
    sink = models.PdReceiver(r.bus, 0)
    r.device(sink.run())
    messages = (specs.SOURCE_CAP, specs.PS_RDY)
    await r.start(b"".join(bytes([len(m)]) + m for m in messages) + b"\0", mask=3)
    await r.halted(120_000)
    # sigrok closes a packet after 1 ms of silence.
    await ClockCycles(dut.clk, 61_000)
    if strict:
        assert sink.messages == list(messages)
        assert not int(dut.uio_oe.value) & 1, "the line must be let go"
    return r.bus


# Situations the recordings above do not show.


@cocotb.test()
@cocotb.parametrize((("stretch", "address", "want"), [(0.0, 0x51, 1), (3000.0, 0x50, 2)]))
async def test_i2c_failures(dut, stretch: float, address: int, want: int) -> None:
    """Nobody at the address (1), or a target that never lets go of the clock (2)."""
    await reset_dut_hardened(dut)
    r = await rig(dut, ROOT / "programs" / "i2c_regs.hex", True)
    memory = models.I2cMemory(r.bus, 0, 1, 0x50, stretch_us=stretch)
    r.device(memory.run())
    await r.start(bytes([1, address << 1, 0]))
    await r.halted(200_000)
    assert await r.received() == bytes([want])


@cocotb.test()
async def test_spi_target_corners(dut) -> None:
    """Mode 3, an unknown command, a transfer cut off after 5 bits, then a good one."""
    await reset_dut_hardened(dut)
    r = await rig(dut, ROOT / "programs" / "spi_target.hex", True)
    host = models.SpiHost(r.bus, 1.0, idle=1)
    await r.start(b"")
    await ClockCycles(dut.clk, 40)
    assert await host.exchange(b"\xab\0") == b"\xff\xff", "an unknown command got a reply"
    await host.cut_off(5)
    assert (await host.exchange(b"\x9f\0\0\0"))[1:] == specs.FLASH_ID
    assert await r.received() == b"\xab\x9f"


@cocotb.test()
async def test_swd_wait(dut) -> None:
    """A busy target answers WAIT. The probe reports it and stops."""
    await reset_dut_hardened(dut)
    r = await rig(dut, ROOT / "programs" / "swd.hex", True, crc={0: PARITY_EVEN})
    target = models.SwdTarget(r.bus, specs.SWD_IDCODE, waits=1)
    r.device(target.run())
    reset = bytes([18]) + b"\xff" * 7 + b"\x9e\xe7" + b"\xff" * 7 + b"\0\0"
    await r.start(reset + bytes([swd_request(True, 0), 0]))
    await r.halted(40_000)
    assert await r.received() == b"\x40"


@cocotb.test()
async def test_ps2_conversation(dut) -> None:
    """The PC interrupts a byte, then sends a good command and a damaged one."""
    await reset_dut_hardened(dut)
    r = await rig(dut, ROOT / "programs" / "ps2_keyboard.hex", True, crc={0: PARITY_ODD})
    pc = models.Ps2Host(r.bus, 0, 1)
    r.device(pc.run())
    await r.start(b"\x2a")
    await pc.inhibit(4)
    await models.wait_us(1200)
    assert pc.received == [0x2A], "the interrupted byte must be sent again"
    await pc.command(0xED)
    await models.wait_us(1400)
    await pc.command(0xF4, good_parity=False)
    await models.wait_us(1400)
    assert pc.received == [0x2A, 0xFA, 0xFE]
    assert await r.received() == b"\xed\xf4"


@cocotb.test()
async def test_mdio_nobody_home(dut) -> None:
    """No PHY at the address: the pull-up answers with ones, and the next read still works."""
    await reset_dut_hardened(dut)
    r = await rig(dut, ROOT / "programs" / "mdio.hex", True)
    phy = models.MdioPhy(r.bus, 0, 1, 1, {2: specs.PHY_ID[0]})
    r.device(phy.run())
    await r.start(mdio_frame(22, 2, 5, 2) + mdio_frame(22, 2, 1, 2))
    await r.halted(200_000)
    assert await r.received() == bytes.fromhex("ffff 2000")


@cocotb.test()
async def test_st7735_pause(dut) -> None:
    """The host is silent for longer than the watchdog lasts. The program waits for it."""
    await reset_dut_hardened(dut)
    r = await rig(dut, ROOT / "programs" / "st7735.hex", True)
    panel = models.TftPanel(r.bus)
    r.device(panel.run())
    await r.start(tft_command(0x11))
    await ClockCycles(dut.clk, 70_000)
    assert r.bus.level(0) == 1, "chip select must be high while waiting"
    await burst_write(r.host, 0, tft_command(0x29) + b"\0")
    await r.halted(5_000)
    assert panel.commands == [0x11, 0x29]


async def lane1_bytes(host: Host, count: int) -> bytes:
    return bytes([await host.rx_pop(1) for _ in range(count)])


@cocotb.test()
async def test_can_arbitration(dut) -> None:
    """A node with a lower identifier starts at the same time and wins."""
    await reset_dut_hardened(dut)
    r = await rig(dut, ROOT / "programs" / "can.hex", True, {0: CAN_TX_CRC, 1: CAN_RX_CRC}, route=can_wires)
    node = models.CanNode(r.bus, 1)
    await r.start(can_image(0x123, b"\x55") + b"\0", mask=3)
    await r.bus.edge(1, 0)
    body = models.can_body(0x122, b"")
    won = await node.send(models.stuff(body + models.number_bits(models.crc15(body), 15)) + [1])
    assert won
    await models.wait_us(2)
    assert r.bus.level(5) == 0, "lane 1 must acknowledge the winner"
    await r.halted(20_000)
    assert await r.received() == b"\x02"
    head = await lane1_bytes(r.host, 3)
    assert int.from_bytes(head, "big") & 0x7FFFF == int("".join(map(str, body)), 2)


@cocotb.test()
@cocotb.parametrize(error=[-0.004, 0.004])
async def test_can_receive(dut, error: float) -> None:
    """Lane 1 against a node with a clock 0.4 % off: good, bad CRC, and a stuff error."""
    await reset_dut_hardened(dut)
    body = models.can_body(0x0F0, b"\x00\xff")
    good = models.stuff(body + models.number_bits(models.crc15(body), 15)) + [1]
    wrong = models.stuff(body + models.number_bits(models.crc15(body) ^ 1, 15)) + [1]
    r = await rig(dut, ROOT / "programs" / "can.hex", True, {0: CAN_TX_CRC, 1: CAN_RX_CRC}, route=can_wires)
    node = models.CanNode(r.bus, 1, rate_error=error)
    await r.start(b"\0", mask=3)
    # Three header bytes, two data bytes, two CRC bytes, and the verdict.
    # The damaged frame breaks the stuffing rule after one byte.
    for bits, verdict, length in ((good, 0, 8), (wrong, 1, 8), ([0] * 7, 2, 2)):
        await models.wait_us(30)
        sent = cocotb.start_soon(node.send(bits))
        got: list[int] = []
        while len(got) < length:
            if int(dut.uo_out.value) & 0x20:
                got.append(await r.host.rx_pop(1))
            await ClockCycles(dut.clk, 8)
        await sent
        assert got[-1] == verdict, (verdict, got)
        assert length < 8 or got[3:5] == [0x00, 0xFF]


SCENARIOS: dict[str, Callable[..., Awaitable[Bus]]] = {
    "uart_tx": run_uart_tx,
    **{f"spi_mode{mode}": run_spi for mode in range(4)},
    "usb_ls": run_usb_ls,
    "jtag_idcode": run_jtag_idcode,
    "ws2812": run_ws2812,
    "onewire": run_onewire,
    "i2c_regs": run_i2c_regs,
    "spi_target": run_spi_target,
    "swd": run_swd,
    "ps2_keyboard": run_ps2_keyboard,
    "can": run_can,
    "mdio": run_mdio,
    "st7735": run_st7735,
    "usb_power_delivery": run_usb_power_delivery,
}


async def record(dut, scenario: Callable[..., Awaitable[Bus]], name: str, planted: bool) -> None:
    """Run a program, or its copy with a planted mistake, and save the pins for sigrok."""
    folder = FAULTS if planted else ROOT / "programs"
    await reset_dut_hardened(dut)
    bus = await scenario(dut, folder / f"{name}.hex", not planted)
    divider = next((s.divider for s in specs.SPECS if s.name == name), 1)
    bus.save(TRACES / f"{name}{'.fault' if planted else ''}.bin", divider)


@cocotb.test()
@cocotb.parametrize(name=[cocotb.Param(s, name=s) for s in SCENARIOS], planted=[False] if GATES else [False, True])
async def test_program(dut, name: str, planted: bool) -> None:
    await record(dut, SCENARIOS[name], name, planted)
