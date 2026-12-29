# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""What each program sends, and what sigrok's own decoder must read back.

test_library.py and test_rfid.py record the pins. scripts/sigrok_check.py gives the recording to sigrok.
`fault` is one line of the program and the mistake that replaces it. sigrok must refuse
the recording of that program.
"""

from __future__ import annotations

from dataclasses import dataclass


@dataclass(frozen=True)
class DecodeSpec:
    name: str
    title: str
    decoders: str               # sigrok-cli -P
    annotations: str            # sigrok-cli -A
    expect: tuple[str, ...]     # every line sigrok must print, in order
    fault: tuple[str, str]
    pins: tuple[tuple[int, str], ...]   # the wires worth looking at
    divider: int = 1            # recorded sample rate is 60 MHz / divider


LEDS = bytes.fromhex("20ff0a 00a5c3 ffffff 010203")
SENSOR_SERIAL = bytes.fromhex("28a1b2c3d4e5f6")
SCRATCHPAD = bytes.fromhex("9101 4b46 7fff 0c10")
FLASH_ID = bytes.fromhex("ef4018")
KEYS = bytes.fromhex("1c f0 1c 5a")
UART_BYTE = 0xA6
SPI_BYTE = 0xB1
USB_SETUP = bytes.fromhex("8006000100ff4000")
JTAG_IDCODE = 0x1D2C2001
CAN_ID, CAN_DATA = 0x123, bytes.fromhex("deadbeef00ff")
SWD_IDCODE = 0x0BC11477
SWD_POWER_UP = 0x10000000
I2C_ADDRESS = 0x50
TAG_CONFIG = 0x00148040         # T55xx block 0: RF/64, Manchester, send blocks 1 and 2
EM_CONFIG = 0x0001805F          # EM4305 word 4: RF/64, Manchester, send words 5 and 6
PHY_ADDRESS = 1
PHY_ID = (0x2000, 0x5C90)
TFT_WINDOW = ((2, 4), (1, 2))   # columns, rows
TFT_PIXELS = (0xF800, 0x07E0, 0x001F, 0xFFFF, 0x1234, 0xA5C3)
SOURCE_CAP = bytes.fromhex("a141 2c910108 2cd10200 2cb10400 f4410600")
PS_RDY = bytes.fromhex("a603")
SPI_PINS = ((3, "CS"), (0, "SCK"), (1, "MOSI"), (2, "MISO"))


def spi_spec(mode: int) -> DecodeSpec:
    return DecodeSpec(
        name=f"spi_mode{mode}",
        title=f"SPI controller, mode {mode}",
        decoders=f"spi:clk=0:mosi=1:miso=2:cs=3:cpol={mode >> 1}:cpha={mode & 1}",
        annotations="spi=miso-transfer:mosi-transfer:warnings",
        expect=("B1", "B1"),
        fault=("out p1, msb", "out p1, lsb"),
        pins=SPI_PINS,
    )


SPECS: tuple[DecodeSpec, ...] = (
    DecodeSpec(
        name="uart_tx",
        title="UART",
        decoders="uart:tx=0:baudrate=3750000",
        annotations="uart=tx-start:tx-data:tx-warnings",
        expect=("Start bit", "A6"),
        fault=("out p0, lsb", "out p0, msb"),
        pins=((0, "TX"),),
    ),
    *(spi_spec(mode) for mode in range(4)),
    DecodeSpec(
        name="usb_ls",
        title="USB low speed",
        decoders="usb_signalling:dp=0:dm=1:signalling=low-speed,usb_packet:signalling=low-speed",
        annotations="usb_packet=sync-ok:sync-err:pid:data:crc16-ok:crc16-err:packet-invalid",
        expect=(
            "SYNC: 00000001", "PID: DATA0", *(f"Databyte: {byte:02X}" for byte in USB_SETUP), "CRC16: 0xA4ED",
            "SYNC: 00000001", "PID: ACK",
        ),
        fault=("add wdl, 1          ; count ones for stuffing", "nop"),
        pins=((0, "D+"), (1, "D-")),
    ),
    DecodeSpec(
        name="jtag_idcode",
        title="JTAG",
        decoders="jtag:tck=0:tms=1:tdi=2:tdo=3",
        annotations="jtag=bitstring-tdi:bitstring-tdo",
        expect=(
            "IR TDI: 0001 (0x1), 4 bits", "IR TDO: 0001 (0x1), 4 bits",
            f"DR TDI: {'1' * 32} (0xffffffff), 32 bits",
            f"DR TDO: {JTAG_IDCODE:032b} ({JTAG_IDCODE:#x}), 32 bits",
        ),
        fault=("ldi x, 0xDF", "ldi x, 0xBF"),
        pins=((0, "TCK"), (1, "TMS"), (2, "TDI"), (3, "TDO")),
    ),
    DecodeSpec(
        name="i2c_regs",
        title="I2C register read",
        decoders="i2c:scl=0:sda=1",
        annotations="i2c=start:repeat-start:stop:nack:address-read:address-write:data-read:data-write:warnings",
        expect=(
            "Start", "Write", "Address write: 50", "Data write: 10", "Data write: C0", "Data write: DE",
            "Start repeat", "Write", "Address write: 50", "Data write: 10",
            "Start repeat", "Read", "Address read: 50", "Data read: C0", "Data read: DE", "Data read: 12",
            "NACK", "Stop",
        ),
        fault=("jz lastbyte         ; no acknowledge after the last byte", "jmp lastbyte"),
        pins=((0, "SCL"), (1, "SDA")),
    ),
    DecodeSpec(
        name="spi_target",
        title="SPI target (serial flash)",
        decoders="spi:clk=0:mosi=1:miso=2:cs=3",
        annotations="spi=miso-transfer:mosi-transfer:warnings",
        expect=("FF EF 40 18", "9F 00 00 00", "FF 00", "05 00"),
        fault=("ldi x, 3", "ldi x, 2"),
        pins=SPI_PINS,
    ),
    DecodeSpec(
        name="swd",
        title="SWD debug probe",
        decoders="swd:swclk=0:swdio=1",
        annotations="swd",
        expect=(
            "LINERESET", "JTAG->SWD", "LINERESET", "IDCODE", "OK", "0x0bc11477",
            "W CTRL/STAT", "OK", "0x10000000", "R CTRL/STAT", "OK", "0x10000000",
        ),
        fault=("crcstep", "nop"),
        pins=((0, "SWCLK"), (1, "SWDIO")),
    ),
    DecodeSpec(
        name="ps2_keyboard",
        title="PS/2 keyboard",
        decoders="ps2:clk=0:data=1",
        annotations="ps2=word:parity-ok:parity-err",
        expect=("Data: 1c", "Parity OK", "Data: f0", "Parity OK", "Data: 1c", "Parity OK", "Data: 5a", "Parity OK"),
        fault=("crcstep", "nop"),
        pins=((0, "Clock"), (1, "Data")),
    ),
    DecodeSpec(
        name="ws2812",
        title="WS2812 LED strip",
        decoders="rgb_led_ws281x:din=0",
        annotations="rgb_led_ws281x=rgb",
        expect=("#ff200a", "#a500c3", "#ffffff", "#020103"),
        fault=("out p0, msb         ; stay high for a 1, drop for a 0", "out p0, lsb"),
        pins=((0, "Data"),),
    ),
    DecodeSpec(
        name="onewire",
        title="1-Wire controller",
        decoders="onewire_link:owr=0,onewire_network",
        annotations="onewire_network",
        expect=(
            "Reset/presence: true", "ROM command: 0x33 'Read ROM'", "ROM: 0xacf6e5d4c3b2a128",
            "Reset/presence: true", "ROM command: 0xcc 'Skip ROM'", "Data: 0xbe",
            "Data: 0x91", "Data: 0x01", "Data: 0x4b", "Data: 0x46", "Data: 0x7f", "Data: 0xff",
            "Data: 0x0c", "Data: 0x10", "Data: 0x70",
        ),
        fault=("ldi acc, 13", "ldi acc, 1"),
        pins=((0, "Data"),),
        divider=12,
    ),
    DecodeSpec(
        name="can",
        title="CAN 2.0A",
        decoders="can:can_rx=1:nominal_bitrate=500000",
        annotations="can=sof:id:dlc:data:crc-sequence:ack-slot:eof:warnings",
        expect=(
            "Start of frame", "Identifier: 291 (0x123)", "Data length code: 6",
            "Data byte 0: 0xde", "Data byte 1: 0xad", "Data byte 2: 0xbe", "Data byte 3: 0xef",
            "Data byte 4: 0x00", "Data byte 5: 0xff", "CRC-15 sequence: 0x6a6a", "ACK slot: ACK",
            "End of frame",
            "Start of frame", "Identifier: 682 (0x2aa)", "Data length code: 0",
            "CRC-15 sequence: 0x4063", "ACK slot: ACK", "End of frame",
        ),
        fault=("jnz nostuff", "jmp nostuff"),
        pins=((1, "Bus"),),
    ),
    DecodeSpec(
        name="t55xx",
        title="T55xx RFID tag writer",
        # Pauses last 10 field periods or more. sigrok looks for 20 unless told otherwise.
        decoders="t55xx:data=0:start_gap=8:w_gap=8",
        annotations="t55xx=opcode:lock:data:address:password:bitrate",
        expect=(
            "Opcode: 10", "Lock: 0", "Data: 148040", "Addr: 0",
            "Safer Key: 0", "Data Bit Rate: RF/64", "Modulation: Manchester", "PSK-CF: RF/2", "AOR: 0",
            "Max-Block: 2", "PWD: 0", "ST-sequence terminator: 0", "POR delay: 0",
        ),
        fault=("ldi cnt, 56", "ldi cnt, 40"),
        pins=((0, "Coil"),),
        divider=12,
    ),
    DecodeSpec(
        name="mdio",
        title="MDIO (Ethernet PHY control)",
        decoders="mdio:mdc=0:mdio=1",
        annotations="mdio=decode:frame-error",
        expect=(
            "WRITE: 1200 PHYAD: 01 REGAD: 00",
            "READ:  2000 PHYAD: 01 REGAD: 02", "READ:  5C90 PHYAD: 01 REGAD: 03",
            "ADDR: 0008 READ:  9C5A PRTAD: 01 DEVAD: 01",
        ),
        fault=("ldi x, 3", "ldi x, 2"),
        pins=((0, "MDC"), (1, "MDIO")),
    ),
    DecodeSpec(
        name="st7735",
        title="ST7735 color display",
        decoders="st7735:cs=0:clk=1:mosi=2:dc=3",
        annotations="st7735=command:data:description",
        # sigrok names a command when it sees the next one.
        expect=(
            "3A", "05", "36", "COLMOD: Interface pixel format",
            "C8", "29", "MADCTL: Memory data address control",
            "2A", "DISPON: Display on", "00", "02", "00", "04",
            "2B", "CASET: Column address set", "00", "01", "00", "02",
            "2C", "RASET: Row address set",
            *(f"{byte:02X}" for color in TFT_PIXELS for byte in color.to_bytes(2, "big")),
            "00", "RAMWR: Memory write",
        ),
        fault=("set p3, 0", "set p3, 1"),
        pins=((0, "CS"), (1, "SCK"), (2, "MOSI"), (3, "D/C")),
    ),
    DecodeSpec(
        name="em4305",
        title="EM4305 RFID tag writer",
        decoders="em4305:data=0",
        annotations="em4305=opcode:data:address:password:bitrate",
        # sigrok prints data bytes in wire order, so 5F 80 01 00 reads FA 1 80 0.
        expect=(
            "Write word", "Row parity OK", "Addr: 4", "Zero bits", "Row parity OK",
            "Data: FA", "Row parity OK", "Data: 1", "Row parity OK", "Data: 80", "Row parity OK",
            "Data: 0", "Row parity OK", "Column parity OK", "Stop bit",
            "Data rate: RF/64", "Encoder: Manchester", "Zero bits", "Delayed on: No delay",
            "Last default read word: 6", "Read login: 0", "Zero bits", "Write login: 0", "Zero bits",
            "Disable: 0", "Reader talk first: 0", "Zero bits", "Pigeon mode: 0", "Reserved",
        ),
        fault=("ldi cnt, 31", "ldi cnt, 40"),
        pins=((0, "Coil"),),
        divider=12,
    ),
    DecodeSpec(
        name="usb_power_delivery",
        title="USB Power Delivery",
        decoders="usb_power_delivery:cc1=0",
        annotations="usb_power_delivery=type:sop:header:data:crc:eop:warnings:src:snk:payload",
        expect=(
            "SOP", "H:41a1", "(r3) SRC[0]: SOURCE CAP",
            "[0]0801912c", "[1] [Fixed] 5V 3A (15W) [unconstrained]", "[1]0002d12c", "[2] [Fixed] 9V 3A (27W)",
            "[2]0004b12c", "[3] [Fixed] 15V 3A (45W)", "[3]000641f4", "[4] [Fixed] 20V 5A (100W)",
            "CRC:2fd866bd", "EOP",
            "SOP", "H:03a6", "(r3) SRC[1]: PS RDY", "CRC:208d582a", "EOP",
        ),
        fault=("crcstep", "nop"),
        pins=((0, "CC"),),
    ),
)
