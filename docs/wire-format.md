# Fixed-offset binary wire format

This note defines the compact framing demo in `programs/wire_frame.s`. The
protocol lives in the instruction stream. The silicon supplies `pe_edge_sync`,
`pe_crc`, `pe_trig`, `pe_latmon`, and the 256x16 per-lane instruction SRAM.

## Frame layout

Bits are LSB first. Lane 0 P0 is the serial wire, idle high. Each bit is five
core cycles (`OUT`/`IN` plus delay plus `DJNZ`), matching the cut-through
programs.

| Offset | Field | Value in the demo |
| --- | --- | --- |
| 0 | Preamble | `0xAA`. First bit is 0, so idle-high produces a falling lock edge |
| 1 | SFD | `0xD5` |
| 2 | Type | `0xA1` is the target type |
| 3 | Length | Payload bytes, strictly `0..4`. Demo frames use length 0 |
| 4.. | Payload | `length` bytes, omitted when length is 0 |
| trailer | CRC-8 | Reset poly `0x8005` with host width 8, init `0xFF`, over type+length+payload |

A length greater than 4 is rejected without consuming a payload. The parser
never waits on payload bits, so a truncated or oversize header cannot hang the
lane.

## Lock, parse, and handoff

Lane 1 clears `pe_edge_sync` with `SYNC RST`, then `SYNC EDGE P0` waits for the
preamble falling edge. That is the delimiter lock. After a fixed skip across
the preamble, the parser samples SFD, type, length, optional payload, and CRC
at those fixed offsets.

On a matching SFD the lane executes `TSCAP`, raises trigger 0, and starts the
CRC. A valid target frame raises trigger 1. `pe_latmon` therefore measures
ingress-to-accept latency from trigger 0 to trigger 1. A length or CRC fault
raises trigger 2 and returns to hunt. A bad SFD returns to hunt with no
trigger. Trigger lines are held until the parser clears them, which is the
cross-lane `pe_trig` handoff.

Lane 1 pushes the ingress timestamp low byte after each accepted frame. Two
accepted frames must show a later timestamp than the first.

## Lane 0 stimulus

`programs/wire_frame.s` and `programs/wire_frame_tx.s` send, back to back:

1. Valid target frame
2. Bad-SFD noise (`0x00`)
3. Truncated / out-of-bounds length (`LEN=5`, no payload)
4. Bit-flipped CRC (`0xC0` instead of `0xC1`)
5. A second valid target frame

The fifth frame is the resynchronization check: malformed traffic must not
leave the parser hung or deaf.

## Instruction SRAM headroom

The combined image places TX at PC 0 and RX at PC 128, the reset PCs of the
two lanes. Each lane therefore has a 128-word window inside the 256-word SRAM.

| Program | Words | Window | Headroom |
| --- | --- | --- | --- |
| Lane 0 TX | 124 | 128 | 4 |
| Lane 1 RX | 111 | 128 | 17 |
| Combined image | 239 used addresses | 256 | 17 |

Both lanes are inside the 256-word per-lane SRAM.

## Delimiter, stuff, and Manchester hooks

The demo locks with `SYNC EDGE`. The same `pe_edge_sync` block already exposes
the other line codes:

| Hook | Instruction / host control | Role |
| --- | --- | --- |
| Any-edge delimiter | `SYNC EDGE Pn` | Preamble/SFD lock used here |
| Clear history | `SYNC RST` | Arm a new hunt |
| NRZI | `SYNC NRZI Pn` | Execute once per bit: decoded bit into ACC |
| Bit stuff | `SYNC STUFF Pn` | Follows `NRZI`: ACC = {drop stuffed bit, stuff error} |
| Manchester | `SYNC MAN Pn` | Execute twice per bit: ACC = {code violation, 802.3 data bit} |
| Majority | `SYNC MAJ Pn` plus host `WR_EDGE` | Oversample vote; `edge_cfg[2:0]` selects 1/2/4/8 |
| Cut-through FIFO | `CFG 2, 1` | RX `PUSH` of timestamps never stalls on FIFO back-pressure |

`CFG` index 1 still selects the `JMP PIN` sample pin. This demo does not need
it: SFD lock is an edge wait, and later bits are sampled on the fixed delay
grid.

## Measured latency

Measured by cocotb `test_wire_frame_loopback` at the 16.66 ns clock:

| Path | Cycles | Samples |
| --- | --- | --- |
| TX preamble fall to lane-1 P1 accept | 162 | `[162, 162]` |
| `pe_latmon` trigger 0 to trigger 1 on accept | 3 | min=max=3, frames=2, jitter=0 |
| Ingress timestamps of the two valid frames | 38690 then 40200 | progressed |

The two valid frames produced the same 162-cycle ingress-to-accept latency.
Bad-SFD, out-of-bounds length, and CRC-fault frames did not hang the parser,
and the second valid frame still decoded.
