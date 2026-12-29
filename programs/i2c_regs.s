; I2C controller, about 400 kHz at 60 MHz: writes, reads, repeated START, clock stretching.
; P0 = SCL, P1 = SDA. Both are open drain, so the bus needs pull-ups.
; Host stream, one segment after another:
;   n         START, then n bytes out; the first is the address (n up to 127)
;   0x80 + n  START, one address byte out, then n bytes in
;   0x00      STOP
; Pushes every byte read, then a status byte: 0 good, 1 no acknowledge, 2 clock stuck low.
    cfg 1, 1            ; JPIN looks at SDA
    ldi wdh, 0xF0       ; a target may hold SCL low for 1 ms
segment:
    pull
    mov acc, osr
    jz good
    mov x, osr
    oe p1, 0            ; START, or repeated START when SCL is low
    delay 40
    oe p0, 0
    wait pin p0 1
    jtmo stuck
    delay 40
    oe p1, 1
    delay 40
    oe p0, 1
byteout:
    pull
    ldi cnt, 8
bitout:
    mov acc, osr
    shr acc, 7
    jz sendlow
    oe p1, 0
    jmp clockout
sendlow:
    oe p1, 1
clockout:
    shl osr, 1
    delay 68
    oe p0, 0
    wait pin p0 1       ; the target may stretch here
    jtmo stuck
    delay 60
    oe p0, 1
    djnz cnt, bitout
    oe p1, 0            ; acknowledge slot
    delay 72
    oe p0, 0
    wait pin p0 1
    jtmo stuck
    delay 30
    jpin refused
    delay 30
    oe p0, 1
    mov acc, x
    shr acc, 7
    jnz readphase
    djnz x, byteout
    jmp segment

readphase:
    ldi y, 0x7F
    and x
bytein:
    ldi cnt, 8
bitin:
    delay 74
    oe p0, 0
    wait pin p0 1
    jtmo stuck
    delay 30
    in p1, msb
    delay 30
    oe p0, 1
    djnz cnt, bitin
    push
    mov acc, x
    sub acc, 1
    jz lastbyte         ; no acknowledge after the last byte
    oe p1, 1
lastbyte:
    delay 72
    oe p0, 0
    wait pin p0 1
    jtmo stuck
    delay 60
    oe p0, 1
    delay 8
    oe p1, 0
    djnz x, bytein
    jmp segment

refused:
    delay 30
    oe p0, 1
    ldi isr, 1
    jmp stop
stuck:
    ldi isr, 2
    jmp stop
good:
    ldi isr, 0
stop:
    delay 20
    oe p1, 1
    delay 54
    oe p0, 0
    wait pin p0 1
    delay 40
    oe p1, 0            ; SDA rises while SCL is high
    delay 80
    push
    halt
