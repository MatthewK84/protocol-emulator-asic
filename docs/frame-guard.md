# Frame guard

A trading firm must check every order before it reaches the exchange. The simple way is to
receive the whole order, check it, and send it again. That delays every good order by its own
length. The frame guard forwards an order while it is still arriving, and stops the ones that
break a rule before they can count.

`programs/frame_guard.s` does this on the unchanged chip, with both lanes:

- **Lane 0** copies the input to the output, one bit behind.
- **Lane 1** reads the same input, compares each field with its limits, and checks the CRC. If
  something is wrong, it tells lane 0 to stop through a trigger line inside the chip.

## Result

Measured on the RTL pins by `test/test_frame_guard.py`, with a 60 MHz clock and a 10 Mbps line:

| | |
| --- | --- |
| Delay from input pin to output pin | 8 clocks, 133 ns, the same for every edge of every order |
| Time to receive the whole order first | 396 clocks, 6.6 µs |
| Memory | 254 of 256 instructions, both lanes together |

The check itself adds no delay. Lane 0 has spare clocks in each bit, and it looks at the
trigger line there.

## How a limit works

The chip has no compare instruction, and a bit lasts only 6 clocks. So the limit is written
into the program, one instruction for each bit. The value arrives lowest bit first, and one
flag remembers whether the bits so far are above the limit:

- limit bit 1: `flag = flag AND data`
- limit bit 0: `flag = flag OR data`

After the last bit the flag is 1 if the value is too high. The price has an upper and a lower
limit, so both comparisons run in the same bit. That uses all 6 clocks.

A new limit means new instructions. The host rewrites one word for each limit bit that
changes, 8 for the quantity and 32 for the price at most. The supplied image allows a quantity
up to 100 and a price from 9,500 to 10,500.

## Order format

This is our own format, 10 Mbps, lowest bit first, idle high:

| Preamble | Start | Type | Id | Quantity | Price | CRC-8 | End mark |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `0xAA` | `0xD5` | `0x4F` | 8 bits | 8 bits | 16 bits | over type to price | bits 1, 0 |

The receiver accepts an order only if the end mark is there. Lane 0 sends the final 0 only
after lane 1 says the order is good. If lane 1 is stopped or gives no answer, every order is
blocked.

Lane 1 also reports each order to the host: 0 passed, 1 wrong type, 2 quantity, 3 price,
4 CRC, then the id. The id is 0 if the type is wrong.

## Tests

The sender and the exchange in `test/library/orders.py` are written separately from the
program. The tests cover:

- both sides of every limit, with 3 idle bits between orders
- random limits, with 240 random orders on and around them
- a wrong CRC, a wrong start byte, noise, and an order that breaks off
- lane 1 stopped: nothing gets through
- the two lanes seeing an edge one clock apart, with a sender clock 0.1 % off

## Limits

- Only this order format. **10 Mbps Ethernet does not fit:** its Manchester code has two
  halves per bit, and copying both takes 5 of the 6 clocks, which leaves no time to
  look at the trigger line.
- The two input pins must be wired together outside the chip.
- After a CRC error or noise, the guard waits until the line has been idle for 42 bits.
- If the line stays idle for more than 65,536 clocks, the wait starts again. An order that
  arrives in that same clock or two is forwarded 1 or 2 clocks later than usual.
- Simulated only. It has not run on a board.
