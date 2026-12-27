; I2C controller write of one byte. P0=SCL, P1=SDA, open-drain via OE.
; Drive low: SET 0 + OE 1. Release: OE 0. External Pmod pull-ups required.
; Target address 0x50, data byte supplied in TX FIFO. The delays
; are short for simulation: one SCL period is about 25 clocks, 2.4 MHz at 60 MHz.
; For a real bus, 400 kHz is 150 clocks and 100 kHz is 600 (use DELAY with X), and
; a DELAY is needed between the SDA change and the SCL release.
    ldi wdl, 64
    set p0, 0
    set p1, 0
    oe p0, 0
    oe p1, 0
    delay 8
    ; START: SDA fall while SCL high
    oe p1, 1
    delay 8
    oe p0, 1
    delay 8
    ; address+W 0xA0
    ldi osr, 0xA0
    ldi cnt, 8
addrloop:
    ; shift MSB onto SDA
    mov acc, osr
    shr acc, 7
    jz sda0
    oe p1, 0
    jmp sclhi
sda0:
    oe p1, 1
sclhi:
    oe p0, 0
    delay 8
    oe p0, 1
    delay 8
    shl osr, 1
    djnz cnt, addrloop
    ; ACK slot: release SDA, sample
    oe p1, 0
    oe p0, 0
    delay 8
    in p1, lsb
    oe p0, 1
    delay 8
    pull
    mov osr, osr
    ldi cnt, 8
    ; reload data into OSR from ACC path: PULL already filled OSR
dataloop:
    mov acc, osr
    shr acc, 7
    jz dsda0
    oe p1, 0
    jmp dscl
dsda0:
    oe p1, 1
dscl:
    oe p0, 0
    delay 8
    oe p0, 1
    delay 8
    shl osr, 1
    djnz cnt, dataloop
    oe p1, 0
    oe p0, 0
    delay 8
    in p1, msb
    oe p0, 1
    delay 8
    ; STOP: SDA rise while SCL high
    oe p1, 1
    delay 4
    oe p0, 0
    delay 8
    oe p1, 0
    push
    halt
