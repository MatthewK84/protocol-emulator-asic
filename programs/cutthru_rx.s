; Cut-through RX on lane 0 P0. Start is EXT_TRIG / trigger 0, not WAIT.
; Sample eight bits with fixed DELAY, pulse P1 at EOF, then HALT.
; The host raises EXT_TRIG after the first data bit is already stable.
    cfg 2, 1
    ldi wdl, 255
    ldi wdh, 16
    oe p0, 0
    oe p1, 1
    set p1, 0
    trigwait 0
    delay 2
    ldi isr, 0
    ldi cnt, 8
bits:
    in p0, lsb
    delay 3
    djnz cnt, bits
    set p1, 1
    trigset 1
    halt
