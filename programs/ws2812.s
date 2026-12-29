; WS2812 LED strip, 800 kbit/s at 60 MHz. P0 = data.
; Host: GRB bytes for each LED. The program stops when the TX side runs dry.
; A bit is 75 clocks: high for 24, then the data bit itself for 24, then low.
; So a 0 is high for 400 ns and a 1 for 800 ns.
    oe p0, 1
byte:
    pull
    ldi cnt, 8
bit:
    set p0, 1
    delay 23            ; a 0 ends here
    out p0, msb         ; stay high for a 1, drop for a 0
    delay 23
    set p0, 0
    delay 25
    djnz cnt, bit
    jtx byte
    ldi y, 70           ; 300 us low: the strip shows the colors
    ldi x, 80
    delayxy
    halt
