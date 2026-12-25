; Wire-format TX on lane 0. P0 serial, idle high, LSB first, 5-cycle bits.
; Each byte is followed by delay 8 so the RX parser can check the field.
; Frame: PRE 0xAA, SFD 0xD5, TYPE, LEN, payload, CRC-8.
; Demo frames use LEN 0. Host sets CRC width to 8; poly/init stay default.
; Sequence: valid, bad SFD, truncated/OOB length, CRC fault, valid.
    oe p0, 1
    set p0, 1
    delay 16

    ; (a) valid target: type 0xA1, len 0, CRC 0xC1
    ldi osr, 0xAA
    ldi x, 8
v1a:
    out p0, lsb
    delay 3
    djnz x, v1a
    ldi osr, 0xD5
    ldi x, 8
v1b:
    out p0, lsb
    delay 3
    djnz x, v1b
    delay 8
    ldi osr, 0xA1
    ldi x, 8
v1c:
    out p0, lsb
    delay 3
    djnz x, v1c
    delay 8
    ldi osr, 0x00
    ldi x, 8
v1d:
    out p0, lsb
    delay 3
    djnz x, v1d
    delay 54
    ldi osr, 0xC1
    ldi x, 8
v1e:
    out p0, lsb
    delay 3
    djnz x, v1e
    set p0, 1
    delay 180

    ; (b) bad-SFD noise
    ldi osr, 0x00
    ldi x, 8
badb:
    out p0, lsb
    delay 3
    djnz x, badb
    set p0, 1
    delay 180

    ; (c) truncated / out-of-bounds length: LEN 5, no payload
    ldi osr, 0xAA
    ldi x, 8
ooba:
    out p0, lsb
    delay 3
    djnz x, ooba
    ldi osr, 0xD5
    ldi x, 8
oobb:
    out p0, lsb
    delay 3
    djnz x, oobb
    delay 8
    ldi osr, 0xA1
    ldi x, 8
oobe:
    out p0, lsb
    delay 3
    djnz x, oobe
    delay 8
    ldi osr, 0x05
    ldi x, 8
oobf:
    out p0, lsb
    delay 3
    djnz x, oobf
    set p0, 1
    delay 180

    ; (d) bit-flipped CRC: 0xC0 instead of 0xC1
    ldi osr, 0xAA
    ldi x, 8
c1a:
    out p0, lsb
    delay 3
    djnz x, c1a
    ldi osr, 0xD5
    ldi x, 8
c1b:
    out p0, lsb
    delay 3
    djnz x, c1b
    delay 8
    ldi osr, 0xA1
    ldi x, 8
c1c:
    out p0, lsb
    delay 3
    djnz x, c1c
    delay 8
    ldi osr, 0x00
    ldi x, 8
c1d:
    out p0, lsb
    delay 3
    djnz x, c1d
    delay 54
    ldi osr, 0xC0
    ldi x, 8
c1e:
    out p0, lsb
    delay 3
    djnz x, c1e
    set p0, 1
    delay 180

    ; (e) subsequent valid frame
    ldi osr, 0xAA
    ldi x, 8
v2a:
    out p0, lsb
    delay 3
    djnz x, v2a
    ldi osr, 0xD5
    ldi x, 8
v2b:
    out p0, lsb
    delay 3
    djnz x, v2b
    delay 8
    ldi osr, 0xA1
    ldi x, 8
v2c:
    out p0, lsb
    delay 3
    djnz x, v2c
    delay 8
    ldi osr, 0x00
    ldi x, 8
v2d:
    out p0, lsb
    delay 3
    djnz x, v2d
    delay 54
    ldi osr, 0xC1
    ldi x, 8
v2e:
    out p0, lsb
    delay 3
    djnz x, v2e
    set p0, 1
    halt
