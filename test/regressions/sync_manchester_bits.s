; Regression: SYNC MAN paired consecutive clocks and returned the first half of
; the bit cell, which is the complement of the data in IEEE 802.3.
; Two samples per 20-clock bit. P1 = data bit, P2 = code violation.
    oe p1, 1
    oe p2, 1
    ldi cnt, 16
    ldi wdl, 200
    trigwait 0
    sync rst
bit:
    sync man p0
    delay 9
    sync man p0
    mov osr, acc
    out p1, lsb
    out p2, lsb
    delay 5
    djnz cnt, bit
    halt
