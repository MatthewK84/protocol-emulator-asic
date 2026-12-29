; SWD probe, about 2 MHz at 60 MHz. P0 = SWCLK out, P1 = SWDIO both ways.
; Host stream, one step after another:
;   n (1 to 127)    n raw bytes out, least significant bit first: line reset, idle clocks
;   request byte    bit 7 is always 1. A write is followed by its 4 data bytes, low byte first
;   0x00            stop
; Each request pushes the ACK in bits 7 to 5: 0x20 is OK, 0x40 WAIT, 0x80 FAULT.
; A read then pushes 4 bytes, low byte first, and 0 if the parity is right.
; Anything but OK stops the program, so the host can look before it goes on.
; Host CRC setup: width 1, poly 1, init 0. That makes the CRC engine a parity bit.
    oe p0, 1
    set p1, 1
    oe p1, 1
step:
    pull
    mov acc, osr
    jz done
    mov x, osr
    shr acc, 7
    jnz request
raw:
    pull
    ldi cnt, 8
rawbit:
    out p1, lsb
    delay 13
    set p0, 1
    delay 13
    set p0, 0
    djnz cnt, rawbit
    djnz x, raw
    jmp step

request:
    ldi cnt, 8
reqbit:
    out p1, lsb
    delay 13
    set p0, 1
    delay 13
    set p0, 0
    djnz cnt, reqbit
    oe p1, 0            ; the target takes the line
    delay 13
    set p0, 1
    delay 13
    set p0, 0
    ldi isr, 0
    ldi cnt, 3
ackbit:
    delay 13
    in p1, lsb          ; just before the rising edge
    set p0, 1
    delay 13
    set p0, 0
    djnz cnt, ackbit
    push
    mov acc, isr
    ldi y, 0x20
    xor acc
    jnz refused
    crcinit
    mov acc, x
    ldi y, 4
    and acc
    ldi x, 4
    jz write

readbyte:
    ldi cnt, 8
readbit:
    delay 12
    in p1, lsb
    crcsteppin p1
    set p0, 1
    delay 13
    set p0, 0
    djnz cnt, readbit
    push
    djnz x, readbyte
    delay 12
    crcsteppin p1
    set p0, 1
    delay 13
    set p0, 0
    crcread
    mov isr, acc
    push
    delay 10
    set p0, 1           ; turnaround
    delay 13
    set p0, 0
    set p1, 0
    oe p1, 1
    jmp step

write:
    delay 13            ; turnaround
    set p0, 1
    delay 13
    set p0, 0
    set p1, 0
    oe p1, 1
writebyte:
    pull
    ldi cnt, 8
writebit:
    mov acc, osr
    crcstep
    out p1, lsb
    delay 11
    set p0, 1
    delay 13
    set p0, 0
    djnz cnt, writebit
    djnz x, writebyte
    crcread
    mov osr, acc
    out p1, lsb
    delay 13
    set p0, 1
    delay 13
    set p0, 0
    delay 4
    set p1, 0
    jmp step

refused:
    delay 13
    set p0, 1
    delay 13
    set p0, 0
    oe p1, 1
done:
    halt
