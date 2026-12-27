# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
#
# USB, JTAG and Ethernet programs on real pins, lane 0 to lane 1. GLS-safe.
# toolchain/tests has the wider sweeps: every bit flip, clock offset and length.

import cocotb
from cocotb.triggers import ClockCycles, RisingEdge
from pins import Wire, boot, reflected_crc, wait_uio
from test import Host, reset_dut_hardened

BIT = 40
CRC16_USB = (16, 0xA001, 0xB001)
CRC5_USB = (5, 0x14, 0x06)
CRC32 = (32, 0xEDB88320, 0xDEBB20E3)


def crc(data: bytes, width: int, poly: int) -> bytes:
    """Textbook reflected CRC with an all-ones preset and XOR, low byte first."""
    ones = (1 << width) - 1
    reg = ones
    for byte in data:
        reg ^= byte
        for _ in range(8):
            reg = (reg >> 1) ^ (poly if reg & 1 else 0)
    return (reg ^ ones).to_bytes(width // 8, "little")


def bits_of(data: bytes) -> list[int]:
    return [(byte >> i) & 1 for byte in data for i in range(8)]


def usb_line(packet: bytes) -> str:
    """J, K and SE0 (0) per bit time for one packet, SYNC to the final J."""
    line = ""
    level = "J"
    ones = 0
    for bit in bits_of(b"\x80" + packet):
        level = level if bit else "KJ"["JK".index(level)]
        line += level
        ones = ones + 1 if bit else 0
        if ones == 6:
            level = "KJ"["JK".index(level)]
            line += level
            ones = 0
    return line + "00J"


async def exchange(host: Host, wire: Wire, tx: bytes, count: int, lead: int) -> list[int]:
    """Run both lanes, feed lane 0, and collect `count` bytes from lane 1.

    The status byte has no TX-full flag, so the host paces itself: one byte per
    byte time on the wire, starting `lead` byte times in. L1_RX_READY says when to pop.
    """
    host.gap = 2
    for byte in tx[:4]:
        await host.tx_push(0, byte)
    await host.start(0x03)
    await host.set_bit(3, 1)
    due = len(wire.pins) + lead * 8 * BIT
    feed = list(tx[4:])
    got: list[int] = []
    while len(got) < count:
        if feed and len(wire.pins) >= due:
            host.gap = 1  # writes work at one clock per phase, reads need two
            await host.tx_push(0, feed.pop(0))
            host.gap = 2
            due += 8 * BIT
        elif int(host.dut.uo_out.value) & 0x20:
            got.append(await host.rx_pop(1))
        else:
            await ClockCycles(host.dut.clk, 1)
        assert len(wire.pins) < 20_000, bytes(got).hex()
    assert not (await host.cmd(0x05, read_n=1))[0] & 0x20, "FIFO overflow"
    return got


async def usb_packet(dut, host: Host, crc_bits: int, tx: bytes, packet: bytes) -> None:
    """Send one packet and compare the wire and what lane 1 decoded."""
    want = usb_line(packet)
    wire = Wire(dut, lambda pins: (pins & 3) << 4)
    task = cocotb.start_soon(wire.run())
    head = bytes([16 + 8 * (len(tx) - 1), 4 * crc_bits + 2])
    if crc_bits == 5:
        head = bytes([16 + 11, 22])
    await host.eng_reset()
    got = await exchange(host, wire, head + tx, len(packet) + 1, 1)
    task.cancel()
    await host.set_bit(3, 0)
    assert bytes(got) == packet + b"\x00", bytes(got).hex()
    first = next(i for i, v in enumerate(wire.pins) if v & 3 == 1)
    levels = [wire.pins[first + BIT * i + BIT // 2] & 3 for i in range(len(want))]
    assert "".join("0KJX"[v] for v in levels) == want, packet.hex()


@cocotb.test()
async def test_usb_low_speed(dut):
    await reset_dut_hardened(dut)
    host = await boot(dut, "usb_ls.hex")
    await reflected_crc(host, *CRC5_USB)
    # SETUP and OUT tokens as any bus capture shows them.
    await usb_packet(dut, host, 5, b"\x2d\x00\x00", b"\x2d\x00\x10")
    await usb_packet(dut, host, 5, b"\xe1\x01\x00", b"\xe1\x01\xe8")
    await usb_packet(dut, host, 0, b"\xd2", b"\xd2")
    await reflected_crc(host, *CRC16_USB)
    for payload in (bytes.fromhex("8006000100004000"), b"\xff\xff\xff", b""):
        packet = b"\xc3" + payload + crc(payload, 16, 0xA001)
        await usb_packet(dut, host, 16, b"\xc3" + payload, packet)


@cocotb.test()
async def test_jtag_idcode(dut):
    await reset_dut_hardened(dut)
    host = await boot(dut, "jtag_idcode.hex")
    for opcode, want in ((0b0001, 0x1D2C2001), (0b1111, 0xFFFFFFFE)):
        await host.eng_reset()
        await host.tx_push(0, 4)
        await host.tx_push(0, opcode)
        wire = Wire(dut, lambda pins: (pins & 7) << 4 | (pins >> 4) & 8)
        task = cocotb.start_soon(wire.run())
        await host.start(0x03)
        await host.set_bit(3, 1)
        for _ in range(4000):
            await RisingEdge(dut.clk)
            if int(dut.uo_out.value) & 0x04:
                break
        else:
            raise AssertionError("the probe did not halt")
        task.cancel()
        await host.set_bit(3, 0)
        data = bytes([await host.rx_pop(0) for _ in range(4)])
        assert int.from_bytes(data, "little") == want, data.hex()
        rises = [i for i in range(1, len(wire.pins)) if wire.pins[i] & ~wire.pins[i - 1] & 1]
        tms = [(wire.pins[i] >> 1) & 1 for i in rises]
        # Reset, Idle, Shift-IR, four bits, Shift-DR, 32 bits, Update-DR, Idle.
        path = "11111" + "0" + "1100" + "0001" + "1100" + "0" * 31 + "1" + "10"
        assert "".join(map(str, tms)) == path


def half_bits(frame: bytes) -> list[int]:
    return [half for bit in bits_of(b"\x55" * 7 + b"\xd5" + frame) for half in (1 - bit, bit)]


@cocotb.test()
async def test_ethernet_loopback(dut):
    await reset_dut_hardened(dut)
    host = await boot(dut, "eth_10baset.hex")
    await reflected_crc(host, *CRC32)
    data = b"123456789"
    frame = data + bytes.fromhex("2639f4cb")  # published CRC-32 check value
    assert crc(data, 32, 0xEDB88320) == frame[-4:]
    wire = Wire(dut, lambda pins: (pins & 1) << 4)
    task = cocotb.start_soon(wire.run())
    got = await exchange(host, wire, bytes([len(data), 1]) + data, len(frame) + 1, 8)
    task.cancel()
    assert bytes(got) == frame + b"\x00", bytes(got).hex()
    first = next(i for i, v in enumerate(wire.pins) if v & 2)
    want = half_bits(frame)
    assert [wire.pins[first + 20 * i + 10] & 1 for i in range(len(want))] == want


@cocotb.test()
async def test_ethernet_monitor_at_ten_megabits(dut):
    """Three clocks per half bit. The bench plays the line, good frame then bad."""
    await reset_dut_hardened(dut)
    host = await boot(dut, "eth_10baset_rx.hex")
    for field, word in enumerate((0xEDB88320, 0xFFFFFFFF, 0xDEBB20E3, 0x60)):
        await host.write_crc(0, field, word)
    data = b"\xff" * 6 + b"\x02\x00\x00\x00\x00\x01\x08\x06" + bytes(46)
    frame = data + crc(data, 32, 0xEDB88320)
    await host.start(0x01)
    await host.set_bit(3, 1)
    for flip, verdict in ((None, 0), (300, 1)):
        halves = half_bits(frame)
        if flip is not None:
            halves[2 * flip : 2 * flip + 2] = reversed(halves[2 * flip : 2 * flip + 2])
        for level in halves + [1] * 5:
            dut.uio_in.value = level
            await ClockCycles(dut.clk, 3)
        dut.uio_in.value = 0
        await ClockCycles(dut.clk, 100)
        assert int(dut.uio_out.value) & 0x0C == (0x08 if verdict else 0x04)
        report = [await host.rx_pop(0) for _ in range(3)]
        assert report == [verdict, len(frame), 0], report
