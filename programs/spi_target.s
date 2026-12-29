; SPI target that stands in for a serial flash. Modes 0 and 3, SCK up to 2 MHz at 60 MHz.
; P0 = SCK in, P1 = MOSI in, P2 = MISO out, P3 = CS_N in.
; Answers 0x9F (read ID) with EF 40 18 and 0x05 (read status) with 00, with no host help.
; Any other command gets no reply. Every command byte goes to the RX FIFO.
    cfg 1, 3            ; JPIN looks at CS_N
    cfg 2, 1            ; a full FIFO must not stall a reply
    ldi wdh, 1
idle:
    oe p2, 0
    wait pin p3 0
    jtmo idle
command:
    ldi cnt, 8
combit:
    wait rise p0
    jtmo gone
    in p1, msb
    djnz cnt, combit
    mov acc, isr
    ldi y, 0x9F
    xor acc
    jz readid
    push
    mov acc, isr
    ldi y, 0x05
    xor acc
    jz readstatus
deselect:
    wait pin p3 1
    jtmo deselect
    jmp idle
gone:
    jpin idle           ; the clock stopped: is the chip still selected?
    jmp combit

readid:
    ldi osr, 0xEF
    oe p2, 1
    push
    ldi x, 3
    ldi cnt, 8
idbit:
    wait fall p0
    jtmo idgone
    out p2, msb
    djnz cnt, idbit
    ldi cnt, 8
    mov acc, x
    sub acc, 2
    jz lastid
    ldi osr, 0x40
    jmp idnext
lastid:
    ldi osr, 0x18
idnext:
    djnz x, idbit
    jmp deselect
idgone:
    jpin idle
    jmp idbit

readstatus:
    ldi osr, 0x00
    oe p2, 1
    ldi cnt, 8
stbit:
    wait fall p0
    jtmo stgone
    out p2, msb
    djnz cnt, stbit
    jmp deselect
stgone:
    jpin idle
    jmp stbit
