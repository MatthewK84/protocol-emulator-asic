; Cut-through TX: four identical 8-bit frames, 4-cycle bits, no WAIT/FIFO.
; P0 = serial data, P1 = SOF strobe. Trigger 0 marks SOF, trigger 1 marks EOF.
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
