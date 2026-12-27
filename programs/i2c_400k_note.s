; Address phase of i2c_write.s with the shortest useful DELAY values. This is a
; simulation demo, not a 400 kHz program: one SCL period is about 13 clocks,
; 4.6 MHz at 60 MHz. 400 kHz needs 150 clocks per SCL period, so set each DELAY
; near 70, and add a DELAY between the SDA change and the SCL release.
    ldi wdl, 64
    set p0, 0
    set p1, 0
    oe p0, 0
    oe p1, 0
    delay 2
    oe p1, 1
    delay 2
    oe p0, 1
    delay 2
    pull
    ldi cnt, 8
addrloop:
    mov acc, osr
    shr acc, 7
    jz sda0
    oe p1, 0
    jmp sclhi
sda0:
    oe p1, 1
sclhi:
    oe p0, 0
    delay 2
    oe p0, 1
    delay 2
    shl osr, 1
    djnz cnt, addrloop
    oe p1, 0
    halt
