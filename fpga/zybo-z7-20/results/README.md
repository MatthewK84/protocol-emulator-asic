# Board results

**All four checks passed on December 30, 2026**, on a Zybo Z7-20 Rev. D.

| Item | Result |
| --- | --- |
| Commit | `a6087d4` |
| Vivado version | 2025.2 |
| Clock | 60 MHz |
| Power source | USB |
| Wired: LD6 green, LD0 to LD2 lit | Pass |
| JE1-JE7 removed: red, LEDs show 1 | Pass |
| JE2-JE3 removed: red, LEDs show 2 | Pass |
| SW1 up, BTN0 pressed | Pass: the count reached its limit of 65,535 passes with LD6 green |
| Video | Taken for every check. Not published yet |

The repeat run agrees with the simulation. On video the pass count goes up by 1,024 every
6.7 seconds. In simulation one pass takes 6.517 ms, and 1,024 of them take 6.67 seconds.

## What went wrong first

- The first load attempt crashed the Windows laptop. A later one worked. The cause is not known.
- On the first good load, LD6 stayed blue and BTN0 did nothing. A small test design,
  [`boardcheck`](../boardcheck/), showed that the clock was healthy. After the switches had been
  moved and the same bitstream loaded again, it passed. A poor contact in SW0 would explain
  this, but that is not proven.

## Size and timing

Output of `python report.py build\60`:

| Measurement | Value |
| --- | --- |
| LUT | 2302 of 53200 |
| FF | 1279 of 106400 |
| BRAM tile | 6 of 140 |
| WNS(ns) | 4.021 |
| TNS(ns) | 0.000 |
| WHS(ns) | 0.043 |
| THS(ns) | 0.000 |
