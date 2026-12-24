; Same open-drain I2C controller as i2c_write.s with shorter DELAY values
; intended for 400 kHz class timing once the clock period is known.
; Scale DELAY after PnR closes timing; this file is the 400 kHz template.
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
