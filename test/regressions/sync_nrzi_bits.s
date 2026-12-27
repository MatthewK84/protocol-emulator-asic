; Regression: SYNC NRZI/STUFF advanced every clock instead of once per bit.
; Samples P0 every 22 clocks (USB low speed at 33 MHz).
; P1 = decoded bit, P2 = stuff error, P3 = drop this (stuffed) bit.
    oe p1, 1
    oe p2, 1
    oe p3, 1
    ldi cnt, 24
    ldi wdl, 200
    trigwait 0
    sync rst
bit:
    sync nrzi p0
    mov osr, acc
    out p1, lsb
    sync stuff p0
    mov osr, acc
    out p2, lsb
    out p3, lsb
    delay 14
    djnz cnt, bit
    halt
