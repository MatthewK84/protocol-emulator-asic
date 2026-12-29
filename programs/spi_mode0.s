; SPI controller mode 0: P0=SCK idle low, P1=MOSI, P2=MISO, P3=CS_N.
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
    out p1, msb
    delay 4
    set p0, 1
    in p2, msb
    delay 4
    set p0, 0
    djnz cnt, bitloop
    set p3, 1
    push
    halt
