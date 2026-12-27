# External Pmod: pinout, schematic and BOM

One 12-pin Pmod for the `uio` header that connects the chip to USB low speed, RS-485,
CAN, I2C, or a 10BASE-T receive line. Fit only the blocks you need.

**Status: a paper design.** It has not been laid out, built, or measured. Pin numbers and
limits come from the datasheets linked in the BOM. Items marked † could not be read
from the datasheet and must be checked before layout.

## Safety rules

1. **Nothing above 3.3 V reaches a `uio`, `ui`, or `uo` pin.** The demo board supplies 3.3 V
   I/O and the chip's inputs [are not 5 V tolerant](https://tinytapeout.com/specs/gpio/).
   One 5 V pull-up can destroy the chip.
2. **Do not connect VBUS, or any other outside supply, to the Pmod's 3.3 V pins.** The
   Pmod is powered by the demo board only.
3. **Never wire an RJ45 to the chip or the receiver directly.** Ethernet cable can carry
   48 V power. The magnetics are the safety barrier: keep all copper away from between
   their two sides.
4. Power off before plugging in the Pmod or moving a jumper. Connect ground first.
5. Before powering the chip, load the program and check with a meter that no jumper joins
   two outputs. A lane pin and a transceiver output on one net will fight.

## Connector

Standard 12-pin Pmod: pins 5 and 11 are ground, 6 and 12 are 3.3 V. `uio` names are from
[`info.yaml`](../../info.yaml). Every signal has a 33 Ω series resistor next to the
connector and an ESD channel on the outside end.

| Pmod pin | `uio` | Lane pin | USB (`usb_ls.s`) | RS-485, 10BASE-T | CAN | I2C (`i2c_write.s`) |
| ---: | --- | --- | --- | --- | --- | --- |
| 1 | `uio[0]` | L0_P0 | VPO, D+ out | D, or R with JP3 at B | D | SCL |
| 2 | `uio[1]` | L0_P1 | VMO, D- out | DE | | SDA |
| 3 | `uio[2]` | L0_P2 | OE, low to send | | | |
| 4 | `uio[3]` | L0_P3 | | | | |
| 7 | `uio[4]` | L1_P0 | VP, D+ in | R with JP3 at A | R | |
| 8 | `uio[5]` | L1_P1 | VM, D- in | | | |
| 9 | `uio[6]` | L1_P2 | | | | |
| 10 | `uio[7]` | L1_P3 | | | | |

`ui_in` and `uo_out` stay with the RP2350, which uses them as the host port:

| Pin | Name | Pin | Name |
| --- | --- | --- | --- |
| `ui[0]` | HOST_SCK | `uo[0]` | HOST_MISO |
| `ui[1]` | HOST_CS_N | `uo[1]` | HOST_READY |
| `ui[2]` | HOST_MOSI | `uo[2]` | L0_HALTED |
| `ui[3]` | HOST_RUN | `uo[3]` | L1_HALTED |
| `ui[4]` | HOST_STEP | `uo[4]` | L0_RX_READY |
| `ui[5]` | EXT_TRIG | `uo[5]` | L1_RX_READY |
| `ui[6]`, `ui[7]` | spare | `uo[6]`, `uo[7]` | TRIG_ANY, HEARTBEAT |

## Schematic

```mermaid
flowchart LR
  J1["J1 Pmod<br/>uio, 3.3 V"] --> R["RN1, RN2 33 Ω<br/>U1, U2 ESD"]
  R --> USB["U3 TUSB1106"] --> J2["J2 USB, no VBUS"]
  R --> RS["U4 THVD1450"] --> J3["J3 RS-485 A, B"]
  T1["T1 magnetics"] -->|JP4| RS
  J5["J5 RJ45"] --> T1
  R --> CAN["U5 SN65HVD230"] --> J4["J4 CANH, CANL"]
  R --> I2C["JP1, JP2 pull-ups<br/>U6 PCA9306"] --> J6["J6 I2C 3.3 V and 5 V"]
```

Net tables, one row per connection. `S0` to `S7` are the board side of the series
resistors for `uio[0]` to `uio[7]`. Each supply pin also has 100 nF to ground beside it,
and the Pmod's 3.3 V has 10 µF.

### U3, TUSB1106PW, low-speed USB

Only 3.3 V is used, in the datasheet's regulator bypass mode: VCC(5.0) and Vreg(3.3) tied
together at 3.0 to 3.6 V.

| Pin | Name | Net |
| ---: | --- | --- |
| 1 | Vpu(3.3) | R1 1.5 kΩ to **D-** |
| 2 | SOFTCON | JP5: 3.3 V attaches the device, ground detaches it |
| 3 | OE | S2, with 10 kΩ to 3.3 V so the bus is released while the chip is idle |
| 4 | RCV | not connected |
| 5, 6 | VP, VM | S4, S5 |
| 7 | SUSPND | ground |
| 8 | GND | ground |
| 9 | VCC(I/O) | 3.3 V |
| 10 | SPEED | ground: 1.5 Mbps with 75 to 300 ns edges |
| 11, 12 | D-, D+ | R2, R3 33 Ω 1 % to J2, ESD at J2 |
| 13, 14 | VPO, VMO | S0, S1 |
| 15, 16 | Vreg(3.3), VCC(5.0) | 3.3 V |

`J2` carries D+, D-, and ground. Leave VBUS open. The program changes D- one clock after D+,
so the transceiver sees SE0 or its "illegal" both-high input for 16.7 ns at each edge. Its
75 ns edges should hide that, but look at the crossover with an oscilloscope first.

### U4, THVD1450, RS-485 and 10BASE-T receive

| Pin | Name | Net |
| ---: | --- | --- |
| 1 | R | JP3: A to S4, B to S0 |
| 2 | RE | ground |
| 3 | DE | S1 with JP3 at A, ground with JP3 at B |
| 4 | D | S0 with JP3 at A, ground with JP3 at B |
| 5, 8 | GND, VCC | ground, 3.3 V |
| 6, 7 | A, B | J3 with JP4 at RS-485, or the T1 secondary with JP4 at Ethernet |

- **JP3** has to switch pins 1, 3 and 4 together (a 3-pole jumper block). A is for
  `eth_10baset.s`, which sends on lane 0 and receives on lane 1. B is for
  `eth_10baset_rx.s`, which receives on lane 0 and never sends.
- **Termination** across A and B: JP6 fits 120 Ω for RS-485 or 100 Ω for Ethernet.
- **T1** receive winding: cable pair (RJ45 pins 3 and 6) on one side, A and B on the
  other, center tap to ground through 10 nF. Pin numbers †.
- This is a listening experiment. An RS-485 receiver has no 10BASE-T squelch or
  filter, so noise on a quiet line can look like data. The transmit pair stays open:
  this board does not make a compliant 10BASE-T transmitter.

### U5, SN65HVD230, CAN

| Pin | Name | Net |
| ---: | --- | --- |
| 1 | D | S0 |
| 2, 3 | GND, VCC | ground, 3.3 V |
| 4 | R | S4 |
| 5 | Vref | not connected |
| 6, 7 | CANL, CANH | J4, 120 Ω across them through JP7 |
| 8 | RS | 10 kΩ to ground: slope control, for short experimental buses |

There is no CAN program yet. The CRC unit is tested with CRC-15/CAN.

### I2C

| Part | Net |
| --- | --- |
| JP1, R4, R5 | 4.7 kΩ from S0 (SCL) and S1 (SDA) to 3.3 V |
| JP2, R6, R7 | 2.2 kΩ from S0 and S1 to 3.3 V |

Fit JP1 for 100 kHz, JP2 for 400 kHz or long wires, neither when the bus has its own
pull-ups. With both, each line sinks 2.2 mA. For a **5 V** I2C device, go through U6,
PCA9306: pin 1 ground, 2 VREF1 to 3.3 V, 3 and 4 to S0 and S1, 5 and 6 to the 5 V SDA2 and
SCL2 with their own pull-ups to 5 V, and 7 VREF2 with 8 EN through 200 kΩ to 5 V. The 5 V
comes in on J6 and goes nowhere else.

### 5 V push-pull signals

For a 5 V input such as a UART, put an SN74LVC2T45 between the device and the Pmod: VCCA on
3.3 V, VCCB on 5 V, and DIR low so that data runs from B to A. Do not use a resistor
divider or the chip's clamp diodes.

## BOM

| Ref | Part | Purpose | Supply | Limits |
| --- | --- | --- | --- | --- |
| U1, U2 | TI [TPD4E05U06](https://www.ti.com/product/TPD4E05U06)DQA | ESD, four lines each | none | 5.5 V working, 0.5 pF, ±12 kV contact |
| RN1, RN2 | 33 Ω, 4 × 0603 array or 8 × 0603 | Damping and fault current | | |
| U3 | TI [TUSB1106](https://www.ti.com/product/TUSB1106)PW | USB transceiver | 3.0 to 3.6 V, bypass mode | logic pins 1.65 to 3.6 V |
| U4 | TI [THVD1450](https://www.ti.com/product/THVD1450)D | RS-485, 50 Mbps | 3 to 5.5 V, use 3.3 V | bus ±18 V absolute maximum |
| U5 | TI [SN65HVD230](https://www.ti.com/product/SN65HVD230)D | CAN, 1 Mbps | 3 to 3.6 V | bus -4 to 16 V absolute maximum |
| U6 | TI [PCA9306](https://www.ti.com/product/PCA9306)DCT | I2C to 5 V | VREF1 3.3 V, VREF2 5 V | 5.5 V |
| U7 | TI [SN74LVC2T45](https://www.ti.com/product/SN74LVC2T45)DCT | 5 V to 3.3 V, two lines | 1.65 to 5.5 V each side | 6.5 V absolute maximum |
| T1 | Pulse HX1188NL, 1:1, SOIC-16 | Ethernet isolation | none | isolation rating † |
| J1 | 2 × 6 right-angle 2.54 mm pin header | Pmod | 3.3 V | |
| J2 | USB Micro-B receptacle, VBUS pin open | USB | | D+ and D- only |
| J3, J4, J6 | 2- to 4-way 3.5 mm screw terminal | RS-485, CAN, I2C | | |
| J5 | RJ45 without built-in magnetics | Ethernet receive pair | | cable side of T1 only |
| R1 | 1.5 kΩ 1 % | Low-speed pull-up on D- | from Vpu(3.3) | |
| R2, R3 | 33 Ω 1 % | USB source match | | |
| R4, R5 / R6, R7 | 4.7 kΩ / 2.2 kΩ | I2C pull-ups | 3.3 V only | |

TI lists the TUSB1106 family as active, but some ordering codes are discontinued, so check
stock for the PW package. Do not order the HX1188**T**: that code is obsolete.
