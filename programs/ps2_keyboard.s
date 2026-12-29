; PS/2 keyboard, 12.5 kHz at 60 MHz. P0 = clock, P1 = data. Both are open drain.
; Host: scan codes go in the TX FIFO. Commands from the PC come out of the RX FIFO.
; The keyboard answers a command by itself: FA if the parity was right, FE if not.
; If the PC holds the clock low in the middle of a byte, the byte is sent again.
; Host CRC setup: width 1, poly 1, init 1. That makes the CRC engine an odd parity bit.
idle:
    ldi wdh, 1
    cfg 1, 1            ; JPIN looks at data
    wait pin p0 1       ; the PC may hold the clock
    jtmo idle
    jnpin receive       ; clock high and data low: the PC wants to send
    jtx fetch
    jmp idle

fetch:
    pull
send:                   ; build start, 8 data bits, parity, stop in OSR and ISR
    mov x, osr          ; kept in case the byte has to go again
    crcinit
    mov acc, osr
    ldi cnt, 8
parity:
    crcstep
    shr acc, 1
    djnz cnt, parity
    crcread
    shl acc, 1
    add acc, 4
    mov y, acc
    mov acc, x
    shr acc, 7
    or acc
    mov isr, acc
    shl osr, 1
    ldi y, 1
    cfg 1, 0            ; JPIN looks at the clock
    ldi wdl, 2
    ldi cnt, 8
txbit:
    mov acc, osr
    and acc
    jz txlow
    oe p1, 0
    jmp txclock
txlow:
    oe p1, 1
    nop
txclock:
    shr osr, 1
    ldi acc, 5
txsetup:
    delay 239
    djnz acc, txsetup
    jnpin inhibited     ; the clock is low, but not because of us
    oe p0, 1
    ldi acc, 10
txheld:
    delay 239
    djnz acc, txheld
    oe p0, 0
    ldi acc, 5
txrest:
    delay 239
    djnz acc, txrest
    djnz cnt, txbit
    mov osr, isr
    ldi cnt, 3
    djnz wdl, txbit
    oe p1, 0
    jmp idle

inhibited:
    oe p1, 0
    ldi wdh, 1
    wait pin p0 1
    jtmo inhibited
    mov osr, x
    jmp send

receive:
    crcinit
    ldi cnt, 10         ; 8 data bits, parity, stop
rxbit:
    ldi acc, 10
rxheld0:
    delay 239
    djnz acc, rxheld0
    oe p0, 1
    ldi acc, 10
rxheld:
    delay 239
    djnz acc, rxheld
    oe p0, 0
    ldi acc, 5
rxsetup:
    delay 239
    djnz acc, rxsetup
    mov acc, cnt
    sub acc, 1
    jz rxstop           ; the stop bit is not data
    crcsteppin p1
    sub acc, 1
    jz rxnext           ; parity goes into the check only
    in p1, lsb
    jmp rxnext
rxstop:
    oe p1, 1            ; acknowledge: data low for one more clock
rxnext:
    djnz cnt, rxbit
    push
    ldi acc, 5
rxack0:
    delay 239
    djnz acc, rxack0
    oe p0, 1
    ldi acc, 10
rxack:
    delay 239
    djnz acc, rxack
    oe p0, 0
    ldi acc, 5
rxack1:
    delay 239
    djnz acc, rxack1
    oe p1, 0
    ldi acc, 40
rxpause:
    delay 239
    djnz acc, rxpause
    crcread
    ldi osr, 0xFA
    jz send
    ldi osr, 0xFE
    jmp send
