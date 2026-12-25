; Dual-lane wire-format demo. Lane 0 TX at PC 0, lane 1 RX parser at PC 128.
; Host CRC width must be 8 on both lanes. See docs/wire-format.md.
.org 0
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

.org 128
    ; Lane 1 RX parser. Preamble supplies the pe_edge_sync lock edge.
    ; SFD, type, length, and CRC are sampled at fixed offsets.
    cfg 2, 1
    cfg 1, 0
    ldi wdl, 255
    ldi wdh, 16
    oe p0, 0
    oe p1, 1
    set p1, 0
    sync rst

hunt:
    trigclr 0
    trigclr 1
    trigclr 2
    sync rst
    sync edge p0
    jtmo rxdone
    jpin waitfall
    jmp locked
waitfall:
    sync edge p0
    jtmo rxdone
locked:
    ; Skip the 8-bit preamble and land on the first SFD bit.
    delay 39
    ldi isr, 0
    ldi cnt, 8
sfd:
    in p0, lsb
    delay 3
    djnz cnt, sfd
    mov acc, isr
    ldi y, 0xD5
    xor acc
    jnz hunt
    tscap
    crcinit
    delay 2
    ldi isr, 0
    ldi cnt, 8
typ:
    in p0, lsb
    mov acc, isr
    shr acc, 7
    crcstep
    djnz cnt, typ
    mov wdl, isr
    delay 7
    ldi isr, 0
    ldi cnt, 8
lenb:
    in p0, lsb
    mov acc, isr
    shr acc, 7
    crcstep
    djnz cnt, lenb
    mov x, isr
    mov acc, x
    jz skippay
    sub acc, 1
    jz pay
    sub acc, 1
    jz pay
    sub acc, 1
    jz pay
    sub acc, 1
    jz pay
    jmp fault
pay:
    delay 4
    ldi cnt, 8
pbits:
    in p0, lsb
    mov acc, isr
    shr acc, 7
    crcstep
    djnz cnt, pbits
    djnz x, pay
skippay:
    delay 53
    ldi isr, 0
    ldi cnt, 8
crcb:
    in p0, lsb
    delay 3
    djnz cnt, crcb
    get acc, crc0
    ldi y, 0
    mov y, isr
    xor acc
    jnz fault
    mov acc, wdl
    ldi y, 0xA1
    xor acc
    jnz hunt
    get acc, tsl
    mov isr, acc
    push
    get acc, tsh
    mov isr, acc
    push
    trigset 0
    delay 2
    trigset 1
    set p1, 1
    delay 2
    set p1, 0
    trigclr 0
    trigclr 1
    ldi wdl, 255
    get acc, fifo
    shr acc, 4
    sub acc, 4
    jz rxdone
    jmp hunt

fault:
    trigset 2
    set p1, 1
    delay 2
    set p1, 0
    trigclr 2
    trigclr 0
    ldi wdl, 255
    jmp hunt

rxdone:
    halt
