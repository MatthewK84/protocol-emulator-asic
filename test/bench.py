# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
#
# Framing latency benchmark. Run with `make bench`. Every number comes from pin
# activity in the simulation. The seed sets host timing, payloads, and bit errors.
# scripts/bench_report.py merges the raw files and rejects jitter.

import json
import os
import random
from collections.abc import Awaitable, Callable
from dataclasses import asdict, dataclass, field
from pathlib import Path

import cocotb
from cocotb.triggers import ClockCycles, RisingEdge

from test import ROOT, Host, pulse_reset, reset_dut_hardened
from test_crc import CRC16, configure

SEED = int(os.environ.get("BENCH_SEED", "20270118"))
OUT = Path(os.environ.get("BENCH_OUT", "output/bench"))
RUN, EXT_TRIG = 3, 5


@dataclass
class Frame:
    """Clock numbers inside one run; None where the workload has no such event."""

    start: int
    end: int
    sfd: int | None = None
    crc_done: int | None = None
    trigger: int | None = None


@dataclass
class Workload:
    name: str
    program: str
    kind: str
    measures: str
    deterministic: bool
    frames: list[Frame] = field(default_factory=list)
    periods: list[int] = field(default_factory=list)
    gaps: list[int] = field(default_factory=list)
    note: str = ""


@dataclass
class Trace:
    uo: list[int] = field(default_factory=list)
    uio: list[int] = field(default_factory=list)


Loop = Callable[[int, int], int]


def edges(samples: list[int], bit: int, rising: bool) -> list[int]:
    want = 1 if rising else 0
    return [
        i
        for i in range(1, len(samples))
        if ((samples[i] >> bit) & 1) == want and ((samples[i - 1] >> bit) & 1) != want
    ]


async def load(dut, name: str) -> Host:
    await pulse_reset(dut)
    host = Host(dut, gap=3)
    text = (ROOT / "programs" / f"{name}.hex").read_text(encoding="utf-8")
    for addr, tok in enumerate(text.split()):
        if int(tok, 16) != 0:
            await host.write_imem_word(addr, int(tok, 16))
    return host


async def record(dut, mask: int, limit: int, wire: Loop | None) -> Trace:
    """Sample all pins each clock until every started lane halts."""
    trace = Trace()
    halted = mask << 2
    for _ in range(limit):
        await RisingEdge(dut.clk)
        uo, uio = int(dut.uo_out.value), int(dut.uio_out.value)
        trace.uo.append(uo)
        trace.uio.append(uio)
        if wire is not None:
            dut.uio_in.value = wire(len(trace.uio) - 1, uio)
        if uo & halted == halted:
            return trace
    raise AssertionError("workload did not halt")


async def run_once(
    dut, host: Host, rng: random.Random, mask: int, limit: int, wire: Loop | None = None,
    during: Awaitable[None] | None = None, settle: int = 0,
) -> Trace:
    """Start from engine reset at a random phase and capture one run."""
    await host.start(mask)
    await ClockCycles(dut.clk, 1 + rng.randrange(37))
    if settle != 0:
        await host.set_bit(RUN, 1)
        await ClockCycles(dut.clk, settle)
        task = cocotb.start_soon(record(dut, mask, limit, wire))
        await host.set_bit(EXT_TRIG, 1)
    else:
        task = cocotb.start_soon(record(dut, mask, limit, wire))
        await host.set_bit(RUN, 1)
    if during is not None:
        await during
    trace = await task
    await host.set_bit(EXT_TRIG, 0)
    await host.set_bit(RUN, 0)
    await ClockCycles(dut.clk, 4)
    return trace


def add_burst(work: Workload, starts: list[int], ends: list[int]) -> None:
    assert len(starts) == len(ends) and starts, (work.name, starts, ends)
    work.frames += [Frame(start=s, end=e, trigger=e) for s, e in zip(starts, ends)]
    work.periods += [b - a for a, b in zip(starts, starts[1:])]
    work.gaps += [s - e for e, s in zip(ends, starts[1:])]


async def tx_frames(dut, rng: random.Random) -> Workload:
    work = Workload("tx", "cutthru_tx", "nominal", "SOF pin to EOF pin", True)
    host = await load(dut, work.program)
    for _ in range(30):
        await host.eng_reset()
        trace = await run_once(dut, host, rng, 1, 600)
        add_burst(work, edges(trace.uio, 1, True), edges(trace.uio, 1, False))
    return work


async def tx_burst(dut, rng: random.Random) -> Workload:
    work = Workload("tx_burst", "frame_burst", "nominal, zero idle bits", "Marker rise to marker fall", True)
    host = await load(dut, work.program)
    for _ in range(4):
        await host.eng_reset()
        trace = await run_once(dut, host, rng, 1, 2400)
        add_burst(work, edges(trace.uio, 1, True), edges(trace.uio, 1, False))
        first = edges(trace.uio, 1, True)[0] + 1
        bits = [(trace.uio[first + 8 * i + 4]) & 1 for i in range(8 * 32)]
        assert bits == [(0xA5 >> (i % 8)) & 1 for i in range(8 * 32)], "burst data"
    work.note = "64 clocks per frame is exactly 8 bits of 8 clocks, so the data pin never idles. The gap is the marker pin only"
    return work


async def host_storm(host: Host, rng: random.Random) -> None:
    """Fill the TX FIFO and keep the host port busy while frames are on the wire."""
    for _ in range(3):
        choice = rng.randrange(4)
        if choice == 0:
            await host.tx_push(0, rng.randrange(256))
        elif choice == 1:
            await host.rx_pop(rng.randrange(2))
        elif choice == 2:
            await host.read_id()
        else:
            await host.cmd(0x05, [], 1)


async def tx_under_host_load(dut, rng: random.Random) -> Workload:
    work = Workload("tx_host_load", "cutthru_tx", "stall", "SOF pin to EOF pin", True)
    host = await load(dut, work.program)
    for _ in range(30):
        await host.eng_reset()
        trace = await run_once(dut, host, rng, 1, 1200, during=host_storm(host, rng))
        add_burst(work, edges(trace.uio, 1, True), edges(trace.uio, 1, False))
    work.note = "Random host commands and FIFO back-pressure during every frame"
    return work


async def loopback(dut, rng: random.Random) -> Workload:
    work = Workload("loopback", "cutthru_loop", "nominal", "Lane 0 SOF pin to lane 1 EOF pin", True)
    host = await load(dut, work.program)
    for _ in range(30):
        await host.eng_reset()
        trace = await run_once(dut, host, rng, 3, 900, wire=lambda _, uio: (uio & 1) << 4)
        add_burst(work, edges(trace.uio, 1, True), edges(trace.uio, 5, True))
    work.gaps.clear()  # the next frame starts on lane 0 while lane 1 finishes
    return work


async def triggered(
    dut, rng: random.Random, work: Workload, mask: int, settle: int, done: Callable[[Trace], int]
) -> Workload:
    """One frame per run, timed from TRIG_ANY."""
    host = await load(dut, work.program)
    for _ in range(100):
        await pulse_reset(dut)  # ENG_RST would keep the trigger lines
        dut.uio_in.value = rng.randrange(256)
        trace = await run_once(dut, host, rng, mask, 400, settle=settle)
        rises = edges(trace.uo, 6, True)
        assert rises, work.name
        work.frames.append(Frame(start=rises[0], trigger=rises[0], end=done(trace)))
    return work


async def cross_trigger(dut, rng: random.Random) -> Workload:
    work = Workload("cross_trigger", "cutthru_xt", "cross-lane trigger", "Trigger to lane 1 pin", True)
    return await triggered(dut, rng, work, 3, 0, lambda trace: edges(trace.uio, 4, True)[0])


async def pin_forward(dut, rng: random.Random) -> Workload:
    work = Workload("pin_forward", "cutthru_fwd", "cross-lane trigger", "Trigger to lane halt", True)
    return await triggered(dut, rng, work, 1, 16, lambda trace: edges(trace.uo, 2, True)[0])


async def rx_frames(dut, rng: random.Random) -> Workload:
    work = Workload("rx", "cutthru_rx", "nominal", "Trigger to EOF pin", True)
    return await triggered(dut, rng, work, 1, 24, lambda trace: edges(trace.uio, 1, True)[0])


class CrcWire:
    """Loop lane 0 to lane 1 and flip one chosen wire bit."""

    def __init__(self, flip: int | None) -> None:
        self.flip = flip
        self.rise = -1

    def __call__(self, now: int, uio: int) -> int:
        if uio & 2 and self.rise < 0:
            self.rise = now
        cell = (now - self.rise - 2) // 20 if self.rise >= 0 else -1
        corrupt = int(bool(uio & 2) and self.flip is not None and cell == self.flip)
        return ((uio & 3) ^ corrupt) << 4


async def crc_frames(dut, rng: random.Random, errors: bool) -> Workload:
    name, kind = ("crc_errors", "error injection") if errors else ("crc", "nominal")
    work = Workload(name, "crc_stream", kind, "Frame start to verdict pin", True)
    host = await load(dut, work.program)
    await configure(host, CRC16)
    rejected = 0
    for _ in range(100):
        await host.eng_reset()
        for byte in (16, 16, rng.randrange(256), rng.randrange(256)):
            await host.tx_push(0, byte)
        flip = rng.randrange(32) if errors else None
        trace = await run_once(dut, host, rng, 3, 1200, wire=CrcWire(flip))
        fall = edges(trace.uio, 1, False)[0]
        good, bad = edges(trace.uio, 6, True), edges(trace.uio, 7, True)
        assert len(good) + len(bad) == 1, (good, bad)
        rejected += len(bad)
        verdict = (good + bad)[0]
        for _ in range(3):
            await host.rx_pop(1)
        first = edges(trace.uio, 1, True)[0]
        work.frames.append(Frame(first, verdict, crc_done=fall, trigger=verdict))
    assert rejected == (100 if errors else 0), f"{name}: rejected {rejected} of 100"
    tails = sorted({f.end - (f.crc_done or 0) for f in work.frames})
    assert len(tails) == 1, tails
    work.note = f"{rejected} of 100 frames rejected; verdict {tails[0]} clocks after the frame ends"
    return work


async def feed_late(dut, host: Host, rng: random.Random) -> None:
    await ClockCycles(dut.clk, 40 + rng.randrange(400))
    await host.tx_push(0, rng.randrange(256))


async def crc_starved(dut, rng: random.Random) -> Workload:
    work = Workload("crc_starved", "crc_stream", "stall", "Frame start to frame end", False)
    host = await load(dut, work.program)
    await configure(host, CRC16)
    for _ in range(40):
        await host.eng_reset()
        for byte in (16, 16, rng.randrange(256)):
            await host.tx_push(0, byte)
        trace = await run_once(dut, host, rng, 3, 2000, wire=CrcWire(None), during=feed_late(dut, host, rng))
        work.frames.append(Frame(edges(trace.uio, 1, True)[0], edges(trace.uio, 1, False)[0]))
        while int(dut.uo_out.value) & 0x20:
            await host.rx_pop(1)
    work.note = "Host sends the second payload byte late, so PULL stalls. Not cut-through; jitter is expected"
    return work


def is_frame_start(line: list[int], at: int) -> bool:
    """True when the preamble and SFD follow: five clocks per bit, two between bytes."""
    cells = [at + 5 * i + 2 * (i // 8) + 2 for i in range(16)]
    return cells[-1] < len(line) and [line[c] for c in cells] == [(0xD5AA >> i) & 1 for i in range(16)]


def wire_frames(trace: Trace) -> list[Frame]:
    """Accepted frames: preamble edge, end of SFD, CRC accept trigger, decision pin."""
    line = [v & 1 for v in trace.uio]
    starts = [i for i in edges(line, 0, False) if is_frame_start(line, i)]
    accepts = edges(trace.uo, 6, True)
    pins = edges(trace.uio, 5, True)
    found: list[Frame] = []
    # Triggers 0 and 2 both reach this pin. A good frame pulses P1 three clocks later.
    for accept in accepts:
        pin = min(e for e in pins if e >= accept)
        if pin == accept:
            continue
        start = max(s for s in starts if s < accept)
        found.append(Frame(start, pin, sfd=start + 82, crc_done=accept, trigger=accept))
    return found


async def wire_format(dut, rng: random.Random) -> Workload:
    work = Workload("wire_format", "wire_frame", "error injection", "Preamble edge to accept pin", True)
    host = await load(dut, work.program)
    for lane in (0, 1):
        await host.write_crc(lane, 3, 8)
    for _ in range(25):
        await host.eng_reset()
        trace = await run_once(dut, host, rng, 3, 20000, wire=lambda _, uio: (uio & 1) << 4)
        frames = wire_frames(trace)
        assert len(frames) == 2, frames
        work.frames += frames
        while int(dut.uo_out.value) & 0x20:
            await host.rx_pop(1)
    work.note = "Good, bad SFD, bad length, bad CRC, good: only the two good frames are timed"
    return work


WORKLOADS: dict[str, Callable[[object, random.Random], Awaitable[Workload]]] = {
    "tx": tx_frames,
    "tx_burst": tx_burst,
    "tx_host_load": tx_under_host_load,
    "rx": rx_frames,
    "loopback": loopback,
    "cross_trigger": cross_trigger,
    "pin_forward": pin_forward,
    "crc": lambda d, r: crc_frames(d, r, False),
    "crc_errors": lambda d, r: crc_frames(d, r, True),
    "crc_starved": crc_starved,
    "wire_format": wire_format,
}


@cocotb.test()
async def bench(dut):
    """Run the workloads named in BENCH_ONLY and write one raw JSON file for each."""
    names = os.environ.get("BENCH_ONLY", ",".join(WORKLOADS)).split(",")
    OUT.mkdir(parents=True, exist_ok=True)
    await reset_dut_hardened(dut)
    for name in names:
        # Each workload has its own stream, so sharding cannot change a result.
        work = await WORKLOADS[name](dut, random.Random(f"{SEED}/{name}"))
        doc = {"seed": SEED, **asdict(work)}
        (OUT / f"raw_{name}.json").write_text(json.dumps(doc), encoding="utf-8")
        dut._log.info("BENCH %s frames=%d", name, len(work.frames))
