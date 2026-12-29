; SPI controller mode 1: CPOL=0 CPHA=1. Sample on falling SCK.
    ldi wdl, 64
    set p0, 0          ; idle levels first, so that no pin glitches
    set p3, 1
    oe p0, 1
    oe p1, 1
    oe p2, 0
    oe p3, 1
    set p3, 0
    pull
    ldi cnt, 8
bitloop:
    set p0, 1
    out p1, msb
    delay 4
    set p0, 0
    in p2, msb
    delay 4
    djnz cnt, bitloop
    set p3, 1
    push
    halt
