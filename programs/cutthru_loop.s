; Dual-lane cut-through loopback.
; Lane 0 TX on P0 with SOF on P1 and trigger 0/1 framing markers.
; Lane 1 waits trigger 0, samples P0 after a fixed delay, pulses P1 at EOF.
.org 0
    cfg 2, 1
    ldi wdl, 255
    oe p0, 1
    oe p1, 1
    set p0, 1
    set p1, 0
    delay 8
    ldi cnt, 4
frame:
    trigclr 1
    trigset 0
    set p1, 1
    ldi osr, 0xA5
    ldi x, 8
bits:
    out p0, lsb
    delay 3
    djnz x, bits
    set p0, 1
    set p1, 0
    trigclr 0
    trigset 1
    delay 8
    trigclr 1
    djnz cnt, frame
    halt

.org 128
    cfg 2, 1
    ldi wdl, 255
    ldi wdh, 16
    oe p0, 0
    oe p1, 1
    set p1, 0
    ldi y, 4
rxframe:
    trigwait 0
    delay 4
    ldi isr, 0
    ldi x, 8
rxbits:
    in p0, lsb
    delay 3
    djnz x, rxbits
    set p1, 1
    delay 1
    set p1, 0
    trigclr 0
    djnz y, rxframe
    halt
