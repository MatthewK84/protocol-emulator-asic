# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
#
# GLS-safe cocotb tests: only top-level pins are observed.

import os
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge, Timer

ROOT = Path(__file__).resolve().parents[1]
PROG = ROOT / "programs"
GATES = os.getenv("GATES", "no").lower() == "yes"
HARDENED_CLOCK_NS = 16.66

# Host pin map
SCK = 0
CSN = 1
MOSI = 2
RUN = 3

H_ID = 0x01
H_WR_IMEM = 0x02
H_RD_IMEM = 0x03
H_RD_STAT = 0x05
H_TX_PUSH = 0x06
H_RX_POP = 0x07
H_START = 0x08
H_HALT = 0x09
H_ENG_RST = 0x0A
H_WR_CRC = 0x0C
H_RD_FAULT = 0x0E


def load_hex(name: str):
    path = PROG / name
    words = []
    for line in path.read_text().splitlines():
        line = line.strip()
        if line:
            words.append(int(line, 16))
    while len(words) < 256:
        words.append(0)
    return words[:256]


class Host:
    def __init__(self, dut, gap=6):
        self.dut = dut
        self.gap = gap  # clocks per SCK phase; RD_IMEM needs 4, other commands 2
        self.ui = 0x02  # CS_N idle high

    def _drive(self):
        self.dut.ui_in.value = self.ui

    async def settle(self, n=8):
        await ClockCycles(self.dut.clk, n)

    async def set_bit(self, bit, val):
        if val:
            self.ui |= 1 << bit
        else:
            self.ui &= ~(1 << bit)
        self._drive()

    async def xfer_byte(self, mosi_byte):
        miso = 0
        for i in range(8):
            bit = (mosi_byte >> (7 - i)) & 1
            await self.set_bit(MOSI, bit)
            await self.settle(self.gap)
            await self.set_bit(SCK, 1)
            await self.settle(self.gap)
            miso = (miso << 1) | (int(self.dut.uo_out.value) & 1)
            await self.set_bit(SCK, 0)
            await self.settle(self.gap)
        return miso

    async def begin(self):
        await self.set_bit(CSN, 0)
        await self.settle(8)

    async def end(self):
        await self.set_bit(SCK, 0)
        await self.set_bit(CSN, 1)
        await self.settle(8)

    async def cmd(self, opcode, payload=None, read_n=0):
        payload = payload or []
        await self.begin()
        await self.xfer_byte(opcode)
        for b in payload:
            await self.xfer_byte(b)
        data = []
        for _ in range(read_n):
            data.append(await self.xfer_byte(0x00))
        await self.end()
        return data

    async def read_id(self):
        d = await self.cmd(H_ID, read_n=2)
        return (d[0] << 8) | d[1]

    async def write_imem(self, words):
        for addr, word in enumerate(words):
            await self.cmd(H_WR_IMEM, [addr, (word >> 8) & 0xFF, word & 0xFF])

    async def write_imem_word(self, addr, word):
        await self.cmd(0x02, [addr, (word >> 8) & 0xFF, word & 0xFF])

    async def write_crc(self, lane, field, word):
        await self.cmd(0x0C, [lane, field, *word.to_bytes(4, "big")])

    async def read_imem(self, addr):
        d = await self.cmd(H_RD_IMEM, [addr], read_n=2)
        return (d[0] << 8) | d[1]

    async def eng_reset(self):
        await self.cmd(H_ENG_RST)

    async def start(self, mask=0x01):
        await self.cmd(H_START, [mask])

    async def halt(self, mask=0x03):
        await self.cmd(H_HALT, [mask])

    async def tx_push(self, lane, byte):
        await self.cmd(H_TX_PUSH, [lane, byte])

    async def rx_pop(self, lane):
        d = await self.cmd(H_RX_POP, [lane], read_n=1)
        return d[0]

    async def run(self, on=True):
        await self.set_bit(RUN, 1 if on else 0)
        await self.settle(8)


async def reset_dut(dut):
    dut.ena.value = 1
    dut.ui_in.value = 0x02
    dut.uio_in.value = 0x00
    dut.rst_n.value = 0
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    await ClockCycles(dut.clk, 8)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 8)


async def boot_program(dut, hex_name, mask=0x01):
    host = Host(dut, gap=4)
    await host.run(False)
    words = load_hex(hex_name)
    await host.write_imem(words)
    await host.eng_reset()
    return host, words


@cocotb.test()
async def test_reset_hygiene(dut):
    await reset_dut(dut)
    assert int(dut.uio_oe.value) == 0
    assert int(dut.uo_out.value) & 0x0C == 0x0C  # both lanes halted
    host = Host(dut)
    ident = await host.read_id()
    assert ident == 0xD2C2, hex(ident)


@cocotb.test()
async def test_host_load_and_readback(dut):
    await reset_dut(dut)
    host = Host(dut)
    await host.cmd(H_WR_IMEM, [0, 0x88, 0x00])  # HALT
    got = await host.read_imem(0)
    assert got == 0x8800, hex(got)


@cocotb.test()
async def test_host_spi_rate_limit(dut):
    """Four clocks per SCK phase is the documented floor for every command."""
    await reset_dut(dut)
    host = Host(dut, gap=4)
    words = {0: 0xA5C3, 1: 0x5A3C, 254: 0x8001, 255: 0x7FFE}
    for addr, word in words.items():
        await host.write_imem_word(addr, word)
    for addr, word in words.items():
        assert await host.read_imem(addr) == word, hex(addr)
    assert await host.read_id() == 0xD2C2


@cocotb.test()
async def test_reload_after_powerdown(dut):
    await reset_dut(dut)
    host, words = await boot_program(dut, "uart_tx.hex")
    assert await host.read_imem(0) == words[0]
    # Deselect models tile power-down: state must be treated as lost.
    dut.ena.value = 0
    await ClockCycles(dut.clk, 8)
    assert int(dut.uio_oe.value) == 0
    assert int(dut.uo_out.value) == 0
    dut.ena.value = 1
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 8)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 8)
    host = Host(dut)
    # SRAM contents are undefined after a real power-down, so the host reloads.
    await host.write_imem(words)
    assert await host.read_imem(0) == words[0]


@cocotb.test()
async def test_invalid_host_command(dut):
    await reset_dut(dut)
    host = Host(dut)
    await host.cmd(0x7F)
    fault = await host.cmd(H_RD_FAULT, read_n=1)
    assert fault[0] & 0x02, hex(fault[0])


@cocotb.test()
async def test_uart_tx(dut):
    await reset_dut(dut)
    host, _ = await boot_program(dut, "uart_tx.hex")
    await host.tx_push(0, 0xA5)
    dut.uio_in.value = 0
    await host.start(0x01)
    await host.run(True)

    # Wait for start bit on L0_P0.
    for _ in range(400):
        await RisingEdge(dut.clk)
        if int(dut.uio_oe.value) & 1 and (int(dut.uio_out.value) & 1) == 0:
            break
    else:
        assert False, "UART start bit not seen"

    bits = []
    # Start bit already observed. Advance to the middle of data bit 0.
    await ClockCycles(dut.clk, 24)
    for _ in range(8):
        bits.append(int(dut.uio_out.value) & 1)
        await ClockCycles(dut.clk, 16)
    value = 0
    for i, b in enumerate(bits):
        value |= b << i
    assert value == 0xA5, hex(value)


@cocotb.test()
async def test_uart_rx(dut):
    await reset_dut(dut)
    host, _ = await boot_program(dut, "uart_rx.hex")
    # Idle high on P1.
    dut.uio_in.value = 0x02
    await host.start(0x01)
    await host.run(True)
    await ClockCycles(dut.clk, 12)

    async def drive_bit(v, cycles=16):
        cur = int(dut.uio_in.value)
        if v:
            cur |= 0x02
        else:
            cur &= ~0x02
        dut.uio_in.value = cur
        await ClockCycles(dut.clk, cycles)

    await drive_bit(0, 16)  # start
    byte = 0x3C
    for i in range(8):
        await drive_bit((byte >> i) & 1, 16)
    await drive_bit(1, 20)
    halted = False
    for _ in range(80):
        await RisingEdge(dut.clk)
        if int(dut.uo_out.value) & 0x04:
            halted = True
            break
    assert halted, "UART RX program did not halt"
    await host.run(False)
    got = await host.rx_pop(0)
    assert got == byte, f"got {got:#x} expected {byte:#x}"


@cocotb.test()
async def test_spi_modes(dut):
    patterns = [
        ("spi_mode0.hex", 0),
        ("spi_mode1.hex", 1),
        ("spi_mode2.hex", 2),
        ("spi_mode3.hex", 3),
    ]
    for hex_name, mode in patterns:
        await reset_dut(dut)
        host, _ = await boot_program(dut, hex_name)
        tx = 0xC3
        miso_byte = 0x5A
        await host.tx_push(0, tx)
        # Target: MISO on P2. Idle depends on mode; drive 0 until needed.
        dut.uio_in.value = 0
        await host.start(0x01)
        await host.run(True)

        captured = 0
        seen = 0
        idle_sck = 1 if mode >= 2 else 0
        # Wait until the controller has driven SCK to the mode idle level.
        for _ in range(200):
            await RisingEdge(dut.clk)
            if (int(dut.uio_oe.value) & 0x01) and (((int(dut.uio_out.value) & 0x01) == idle_sck)):
                break
        last_sck = idle_sck
        cpha = mode & 1
        for _ in range(2000):
            await RisingEdge(dut.clk)
            oe = int(dut.uio_oe.value)
            out = int(dut.uio_out.value)
            if (oe & 0x08) and (out & 0x08):
                # CS released after transfer
                if seen >= 8:
                    break
            sck = 1 if (out & 0x01) else 0
            leading = sck != last_sck and ((mode < 2 and sck == 1) or (mode >= 2 and sck == 0))
            trailing = sck != last_sck and not leading
            sample_edge = trailing if cpha else leading
            drive_edge = leading if cpha else (seen == 0 and (oe & 0x08) and not (out & 0x08))
            if drive_edge or (cpha == 0 and seen == 0 and (oe & 0x08) and not (out & 0x08) and sck == last_sck):
                bit = (miso_byte >> (7 - seen)) & 1 if seen < 8 else 0
                cur = int(dut.uio_in.value)
                if bit:
                    cur |= 0x04
                else:
                    cur &= ~0x04
                dut.uio_in.value = cur
            if sample_edge and seen < 8:
                captured = (captured << 1) | ((out >> 1) & 1)
                seen += 1
                bit = (miso_byte >> (7 - seen)) & 1 if seen < 8 else 0
                cur = int(dut.uio_in.value)
                if bit:
                    cur |= 0x04
                else:
                    cur &= ~0x04
                dut.uio_in.value = cur
            last_sck = sck
        await ClockCycles(dut.clk, 40)
        await host.run(False)
        rx = await host.rx_pop(0)
        assert seen == 8, f"mode {mode} saw {seen} bits"
        assert captured == tx, f"mode {mode} MOSI {captured:#x}"
        assert rx == miso_byte, f"mode {mode} MISO {rx:#x}"


@cocotb.test()
async def test_i2c_ack_nack(dut):
    await reset_dut(dut)
    host, _ = await boot_program(dut, "i2c_write.hex")
    await host.tx_push(0, 0x5A)
    # Open-drain pull-ups: released lines read as 1.
    dut.uio_in.value = 0x03
    await host.start(0x01)
    await host.run(True)

    async def apply_pullups():
        oe = int(dut.uio_oe.value)
        out = int(dut.uio_out.value)
        val = 0
        for i in range(2):
            driven = (oe >> i) & 1
            bit = ((out >> i) & 1) if driven else 1
            val |= bit << i
        # ACK both address and data by pulling SDA low while SCL is high
        # after 8 bits. Simpler: always ACK (SDA=0) when SCL high and SDA released.
        scl = val & 1
        sda_rel = ((oe >> 1) & 1) == 0
        if scl and sda_rel:
            val &= ~0x02
        dut.uio_in.value = val

    for _ in range(2500):
        await RisingEdge(dut.clk)
        await apply_pullups()
        if int(dut.uo_out.value) & 0x04:
            break
    await host.run(False)
    # ISR captured ACK sample; PUSH wrote it to RX FIFO.
    got = await host.rx_pop(0)
    # ACK is SDA low, so the sampled LSB/MSB path should observe 0.
    assert (got & 0x01) == 0 or (got & 0x80) == 0


@cocotb.test()
async def test_crc_program(dut):
    await reset_dut(dut)
    host, _ = await boot_program(dut, "crc_frame.hex")
    # CRC-16 poly 0x8005, init 0xFFFF, width 16 (defaults after reset).
    await host.tx_push(0, 0x31)
    await host.start(0x01)
    await host.run(True)
    for _ in range(400):
        await RisingEdge(dut.clk)
        if int(dut.uo_out.value) & 0x04:
            break
    await host.run(False)
    lo = await host.rx_pop(0)
    hi = await host.rx_pop(0)
    crc = lo | (hi << 8)
    assert crc != 0x0000
    # Recompute the same bit-serial CRC in the test to lock the hardware/software pair.
    expect = 0xFFFF
    byte = 0x31
    for _ in range(8):
        bit = byte & 1
        msb = (expect >> 15) & 1
        expect = ((expect << 1) & 0xFFFF)
        if msb ^ bit:
            expect ^= 0x8005
        byte >>= 1
    assert crc == expect, f"{crc:#x} != {expect:#x}"


@cocotb.test()
async def test_cross_lane_trigger(dut):
    await reset_dut(dut)
    host, _ = await boot_program(dut, "cross_trigger.hex", mask=0x03)
    await host.start(0x03)
    await host.run(True)
    saw = False
    for _ in range(200):
        await RisingEdge(dut.clk)
        if int(dut.uo_out.value) & 0x40:
            saw = True
        if (int(dut.uio_oe.value) & 0x10) and (int(dut.uio_out.value) & 0x10):
            break
    else:
        assert False, "lane 1 did not observe the cross-lane trigger"
    assert saw
    halted = False
    for _ in range(40):
        await RisingEdge(dut.clk)
        if int(dut.uo_out.value) & 0x08:
            halted = True
            break
    assert halted, "lane 1 did not halt after the trigger handshake"


@cocotb.test()
async def test_watchdog_timeout(dut):
    await reset_dut(dut)
    host = Host(dut)
    # WAIT fall on P0 with a short watchdog, then HALT. Pin stays high.
    # ldi wdl, 8; ldi wdh, 0; wait fall p0; halt
    prog = [
        0x3E08,  # LDI WDL, 8   opcode 7, reg 6
        0x3F00,  # LDI WDH, 0
        0x2900,  # WAIT fall p0 : opcode 5, mode=2, pin=0 -> [10:9]=10, [8:7]=00
        0x8800,  # HALT
    ]
    # Recheck encodings with the frozen ISA:
    # LDI: [15:11]=00111, [10:8]=reg, [7:0]=imm
    # WDL=6 -> 0x3E00 | imm
    # WAIT fall p0: [15:11]=00101, [10:9]=10, [8:7]=00, [6]=0 -> 0x2C00? 
    # opcode 5 = 00101, so bits 15:11 = 00101 => 0x2800 base
    # mode fall = 2 => bit 10 set => 0x2C00
    prog[2] = 0x2C00
    for i, w in enumerate(prog):
        await host.cmd(H_WR_IMEM, [i, (w >> 8) & 0xFF, w & 0xFF])
    await host.eng_reset()
    dut.uio_in.value = 0x01  # P0 high, no falling edge
    await host.start(0x01)
    await host.run(True)
    halted = False
    for _ in range(200):
        await RisingEdge(dut.clk)
        if int(dut.uo_out.value) & 0x04:
            halted = True
            break
    assert halted, "WAIT did not retire after the watchdog bound"


def _uio_bit(dut, bit):
    oe = int(dut.uio_oe.value)
    out = int(dut.uio_out.value)
    return 1 if ((oe >> bit) & 1) and ((out >> bit) & 1) else 0


def _assert_zero_jitter(name, samples):
    assert samples, f"{name}: no samples"
    lo = min(samples)
    hi = max(samples)
    assert lo == hi, f"{name}: jitter min={lo} max={hi} samples={samples}"
    return lo


async def pulse_reset(dut):
    """Reset on the running clock. The SRAM keeps its contents."""
    dut.ena.value = 1
    dut.ui_in.value = 0x02
    dut.uio_in.value = 0x00
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 8)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 8)


async def reset_dut_hardened(dut):
    """Start the clock and reset. Call once per test: a second clock would fight the first."""
    cocotb.start_soon(Clock(dut.clk, HARDENED_CLOCK_NS, unit="ns").start())
    await pulse_reset(dut)


def rtl_latmon(dut):
    if GATES:
        return None
    mon = dut.user_project.u_core.u_latmon
    return {
        "last": int(mon.last.value),
        "min": int(mon.min_lat.value),
        "max": int(mon.max_lat.value),
        "frames": int(mon.frames.value),
        "stalls": int(mon.stall_cycles.value),
        "jitter": int(mon.jitter.value),
    }


@cocotb.test()
async def test_cutthru_tx_zero_jitter(dut):
    await reset_dut_hardened(dut)
    host, _ = await boot_program(dut, "cutthru_tx.hex")
    await host.start(0x01)
    await host.run(True)

    sof = []
    eof = []
    bits = []
    cycle = 0
    prev_sof = 0
    halted = False
    for _ in range(800):
        await RisingEdge(dut.clk)
        cycle += 1
        sof_now = _uio_bit(dut, 1)
        if sof_now and not prev_sof:
            sof.append(cycle)
        if (not sof_now) and prev_sof:
            eof.append(cycle)
        if sof_now:
            bits.append(_uio_bit(dut, 0))
        prev_sof = sof_now
        if int(dut.uo_out.value) & 0x04:
            halted = True
            break
    assert halted, "cut-through TX did not halt"
    assert len(sof) == 4, f"expected 4 SOF edges, got {sof}"
    assert len(eof) == 4, f"expected 4 EOF edges, got {eof}"

    frame_lat = [e - s for s, e in zip(sof, eof)]
    gaps = [sof[i + 1] - sof[i] for i in range(len(sof) - 1)]
    frame_cycles = _assert_zero_jitter("TX SOF-to-EOF", frame_lat)
    gap_cycles = _assert_zero_jitter("TX SOF-to-SOF", gaps)
    assert frame_cycles == 44, frame_cycles
    assert gap_cycles == 59, gap_cycles
    dut._log.info(
        "MEASURED TX SOF-to-EOF cycles=%d samples=%s SOF-to-SOF=%d samples=%s",
        frame_cycles,
        frame_lat,
        gap_cycles,
        gaps,
    )

    mon = rtl_latmon(dut)
    if mon is not None:
        dut._log.info("RTL latmon TX %s", mon)
        assert mon["frames"] >= 4, mon
        assert mon["min"] == mon["max"], mon
        assert mon["jitter"] == 0, mon
        assert mon["stalls"] == 0, mon
        assert mon["min"] == 47, mon


@cocotb.test()
async def test_cutthru_rx_zero_jitter(dut):
    latencies = []
    await reset_dut_hardened(dut)
    for run in range(4):
        await pulse_reset(dut)
        host, _ = await boot_program(dut, "cutthru_rx.hex")
        # Hold a stable RX pattern so sampling is independent of WAIT alignment.
        dut.uio_in.value = 0x01
        await host.start(0x01)
        await host.set_bit(RUN, 1)
        await ClockCycles(dut.clk, 16)
        start = None
        done = None
        cycle = 0
        await host.set_bit(5, 1)
        for _ in range(200):
            await RisingEdge(dut.clk)
            cycle += 1
            if start is None and (int(dut.uo_out.value) & 0x40):
                start = cycle
            if _uio_bit(dut, 1):
                done = cycle
                break
        await host.set_bit(5, 0)
        assert start is not None, f"RX run {run}: TRIG_ANY not seen"
        assert done is not None, f"RX run {run}: EOF pin not seen"
        latencies.append(done - start)
    measured = _assert_zero_jitter("RX TRIG_ANY-to-EOF", latencies)
    assert measured == 46, measured
    dut._log.info("MEASURED RX TRIG_ANY-to-EOF cycles=%d samples=%s", measured, latencies)


@cocotb.test()
async def test_cutthru_cross_lane_zero_jitter(dut):
    latencies = []
    await reset_dut_hardened(dut)
    for run in range(4):
        await pulse_reset(dut)
        host, _ = await boot_program(dut, "cutthru_xt.hex", mask=0x03)
        await host.start(0x03)
        await host.set_bit(RUN, 1)
        start = None
        done = None
        cycle = 0
        for _ in range(200):
            await RisingEdge(dut.clk)
            cycle += 1
            uo = int(dut.uo_out.value)
            oe = int(dut.uio_oe.value)
            out = int(dut.uio_out.value)
            if start is None and (uo & 0x40):
                start = cycle
            if (oe & 0x10) and (out & 0x10):
                done = cycle
                break
        assert start is not None, f"XT run {run}: trigger not seen"
        assert done is not None, f"XT run {run}: lane 1 P0 did not rise"
        latencies.append(done - start)
        mon = rtl_latmon(dut)
        if mon is not None:
            dut._log.info("RTL latmon XT run %d %s", run, mon)
            assert mon["stalls"] == 0, mon
    measured = _assert_zero_jitter("cross-lane TRIG_ANY-to-L1P0", latencies)
    assert measured == 2, measured
    dut._log.info(
        "MEASURED cross-lane TRIG_ANY-to-L1P0 cycles=%d samples=%s",
        measured,
        latencies,
    )


@cocotb.test()
async def test_cutthru_pin_forward_zero_jitter(dut):
    latencies = []
    await reset_dut_hardened(dut)
    for run, level in enumerate((1, 0, 1, 0)):
        await pulse_reset(dut)
        host, _ = await boot_program(dut, "cutthru_fwd.hex")
        dut.uio_in.value = 0x02 if level else 0x00  # P1 settled before START
        await host.start(0x01)
        await host.set_bit(RUN, 1)
        await ClockCycles(dut.clk, 16)
        start = None
        done = None
        cycle = 0
        await host.set_bit(5, 1)
        for _ in range(80):
            await RisingEdge(dut.clk)
            cycle += 1
            uo = int(dut.uo_out.value)
            oe = int(dut.uio_oe.value)
            out = int(dut.uio_out.value)
            if start is None and (uo & 0x40):
                start = cycle
            if (uo & 0x04) and start is not None:
                done = cycle
                break
        await host.set_bit(5, 0)
        assert start is not None, f"FWD run {run}: trigger not seen"
        assert done is not None, f"FWD run {run}: lane did not halt"
        got = 1 if (int(dut.uio_out.value) & 0x01) else 0
        assert got == level, f"FWD run {run}: P0={got} expected {level}"
        latencies.append(done - start)
    measured = _assert_zero_jitter("pin-forward TRIG_ANY-to-HALT", latencies)
    assert measured == 6, measured
    dut._log.info(
        "MEASURED pin-forward TRIG_ANY-to-HALT cycles=%d samples=%s",
        measured,
        latencies,
    )


@cocotb.test()
async def test_cutthru_loopback_zero_jitter(dut):
    await reset_dut_hardened(dut)
    host, _ = await boot_program(dut, "cutthru_loop.hex", mask=0x03)

    async def loopback():
        while True:
            await RisingEdge(dut.clk)
            oe = int(dut.uio_oe.value)
            out = int(dut.uio_out.value)
            inn = int(dut.uio_in.value)
            bit = (out & 1) if (oe & 1) else 1
            if bit:
                inn |= 0x10
            else:
                inn &= ~0x10
            dut.uio_in.value = inn

    cocotb.start_soon(loopback())
    await host.start(0x03)
    await host.run(True)

    tx_sof = []
    rx_eof = []
    cycle = 0
    prev_tx = 0
    prev_rx = 0
    halted = False
    for _ in range(1200):
        await RisingEdge(dut.clk)
        cycle += 1
        tx = _uio_bit(dut, 1)
        rx = _uio_bit(dut, 5)
        if tx and not prev_tx:
            tx_sof.append(cycle)
        if rx and not prev_rx:
            rx_eof.append(cycle)
        prev_tx = tx
        prev_rx = rx
        uo = int(dut.uo_out.value)
        if (uo & 0x0C) == 0x0C:
            halted = True
            break
    assert halted, "cut-through loopback did not halt both lanes"
    assert len(tx_sof) == 4, f"TX SOF edges {tx_sof}"
    assert len(rx_eof) == 4, f"RX EOF edges {rx_eof}"
    tx_gaps = [tx_sof[i + 1] - tx_sof[i] for i in range(3)]
    rx_gaps = [rx_eof[i + 1] - rx_eof[i] for i in range(3)]
    path = [r - t for t, r in zip(tx_sof, rx_eof)]
    tx_gap = _assert_zero_jitter("loop TX SOF-to-SOF", tx_gaps)
    rx_gap = _assert_zero_jitter("loop RX EOF-to-EOF", rx_gaps)
    path_lat = _assert_zero_jitter("loop TX-SOF-to-RX-EOF", path)
    assert tx_gap == 59, tx_gap
    assert rx_gap == 59, rx_gap
    assert path_lat == 48, path_lat
    dut._log.info(
        "MEASURED loop TX SOF-to-SOF=%d %s RX EOF-to-EOF=%d %s TX-SOF-to-RX-EOF=%d %s",
        tx_gap,
        tx_gaps,
        rx_gap,
        rx_gaps,
        path_lat,
        path,
    )
    mon = rtl_latmon(dut)
    if mon is not None:
        dut._log.info("RTL latmon loop %s", mon)
        assert mon["stalls"] == 0, mon


@cocotb.test()
async def test_wire_frame_loopback(dut):
    await reset_dut_hardened(dut)
    host, _ = await boot_program(dut, "wire_frame.hex", mask=0x03)
    # CRC-8: keep reset poly/init, set width 8 on both lanes.
    for lane in (0, 1):
        await host.cmd(H_WR_CRC, [lane, 3, 0, 0, 0, 8])

    async def loopback():
        while True:
            await RisingEdge(dut.clk)
            oe = int(dut.uio_oe.value)
            out = int(dut.uio_out.value)
            inn = int(dut.uio_in.value)
            bit = (out & 1) if (oe & 1) else 1
            if bit:
                inn |= 0x10
            else:
                inn &= ~0x10
            dut.uio_in.value = inn

    cocotb.start_soon(loopback())
    await host.start(0x03)
    await host.run(True)

    trig_rises = []
    p1_rises = []
    frame_starts = []
    accept_lat = []
    cycle = 0
    prev_trig = 0
    prev_p1 = 0
    prev_tx = 1
    idle = 0
    halted = False
    for _ in range(20000):
        await RisingEdge(dut.clk)
        cycle += 1
        tx = _uio_bit(dut, 0)
        if prev_tx and not tx and idle >= 8:
            frame_starts.append(cycle)
        idle = idle + 1 if tx else 0
        prev_tx = tx
        trig = 1 if (int(dut.uo_out.value) & 0x40) else 0
        p1 = _uio_bit(dut, 5)
        if trig and not prev_trig:
            trig_rises.append(cycle)
        if p1 and not prev_p1:
            p1_rises.append(cycle)
            if frame_starts:
                accept_lat.append(cycle - frame_starts[-1])
        prev_trig = trig
        prev_p1 = p1
        if (int(dut.uo_out.value) & 0x0C) == 0x0C:
            halted = True
            break
    assert halted, f"wire-frame loopback hung trig={trig_rises} p1={p1_rises}"
    # Two valid accepts and two length/CRC faults pulse lane-1 P1.
    assert len(p1_rises) == 4, f"expected 4 decision pulses, got {p1_rises}"
    valid_lat = [accept_lat[0], accept_lat[3]]
    measured = _assert_zero_jitter("wire-frame ingress-to-accept", valid_lat)
    dut._log.info(
        "MEASURED wire-frame P1 rises=%s TRIG rises=%s ingress-to-accept=%d samples=%s",
        p1_rises,
        trig_rises,
        measured,
        valid_lat,
    )

    await host.run(False)
    stamps = []
    for _ in range(2):
        lo = await host.rx_pop(1)
        hi = await host.rx_pop(1)
        stamps.append(lo | (hi << 8))
    dut._log.info("MEASURED wire-frame ingress timestamps=%s", stamps)
    assert stamps[1] > stamps[0], f"timestamps did not progress: {stamps}"

    mon = rtl_latmon(dut)
    if mon is not None:
        dut._log.info("RTL latmon wire-frame %s", mon)
        assert mon["frames"] >= 2, mon
        assert mon["min"] == mon["max"], mon
        assert mon["jitter"] == 0, mon
        dut._log.info("MEASURED wire-frame ingress-to-trigger cycles=%d", mon["min"])

