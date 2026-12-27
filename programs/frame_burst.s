; Back-to-back 8-bit frames with zero idle bits. Lane 0, one bit every 8 clocks.
; P0 = serial data, never pausing between frames.
; P1 = frame marker: rises one clock before the first bit of each frame.
    cfg 2, 1
    ldi wdl, 255
    oe p0, 1
    oe p1, 1
    ldi osr, 0xA5
    ldi x, 8
    ldi cnt, 32
frame:
    set p1, 1
bit:
    out p0, lsb
    djnz x, hold
    ldi osr, 0xA5       ; last bit is on the wire: load the next frame
    ldi x, 8
    set p1, 0
    delay 1
    djnz cnt, frame
    halt
hold:
    delay 5
    jmp bit
